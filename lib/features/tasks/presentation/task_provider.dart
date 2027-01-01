import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:dispatch_tracking/core/constants/enums.dart';
import 'package:dispatch_tracking/core/errors/result.dart';
import 'package:dispatch_tracking/features/tasks/data/task_repository.dart';
import 'package:dispatch_tracking/features/tasks/domain/task_model.dart';
import 'package:dispatch_tracking/core/utils/sync_log.dart';

/// Task management state provider.
///
/// MUTATION CONTRACT
/// -----------------
/// A mutation is successful **iff the server committed it** — i.e. the atomic
/// RPC returned the updated row. The committed row is applied to local state
/// immediately, so the UI reflects reality without waiting for Realtime.
///
/// Realtime streams are listeners only:
///   * a stream error never flips a succeeded mutation into a failure
///   * a stale stream echo never overwrites a newer committed row
///   * no code path waits on a stream (or on FCM) to decide success
class TaskProvider extends ChangeNotifier {
  final TaskRepository _taskRepository;

  List<Task> _tasks = [];
  List<Task> _rejectedTasks = [];
  Task? _selectedTask;
  bool _isLoading = false;
  bool _isActionLoading = false;
  String? _error;
  String? _actionError;
  StreamSubscription? _tasksSubscription;
  StreamSubscription? _rejectedSubscription;
  StreamSubscription? _taskDetailSubscription;

  // What the provider is currently listening to, so it can re-attach itself
  // after a dropped connection or when the app returns to the foreground.
  bool _adminMode = false;
  String? _driverId;
  String? _detailTaskId;
  Timer? _retryTimer;
  int _retryCount = 0;
  Timer? _pollTimer;
  DateTime? _lastSyncAt;

  /// When data last arrived from the server (stream or periodic refresh).
  DateTime? get lastSyncAt => _lastSyncAt;

  TaskProvider({required TaskRepository taskRepository})
    : _taskRepository = taskRepository;

  List<Task> get tasks => _tasks;
  List<Task> get rejectedTasks => _rejectedTasks;
  Task? get selectedTask => _selectedTask;
  bool get isLoading => _isLoading;
  bool get isActionLoading => _isActionLoading;
  String? get error => _error;
  String? get actionError => _actionError;

  // ──────────────────────────────────────────────────────────────────
  // Stream listeners
  // ──────────────────────────────────────────────────────────────────

  /// Listen to all tasks (Admin).
  ///
  /// [silent] refreshes in the background: no full-screen spinner and no error
  /// screen replacing data that is already on screen.
  Future<void> listenToAllTasks({bool silent = false}) async {
    _adminMode = true;
    _driverId = null;
    _startPolling();
    if (!silent) _setLoading(true);
    final result = await _taskRepository.getAllTasks();
    result.when(
      success: (tasks) {
        _tasks = _reconcile(tasks);
        syncLog('muat', 'tugas n=${tasks.length}');
        _isLoading = false;
        _error = null;
        notifyListeners();
      },
      failure: (error) {
        if (!silent) _error = error;
        _isLoading = false;
        notifyListeners();
      },
    );

    _tasksSubscription?.cancel();
    _tasksSubscription = _taskRepository.getAllTasksStream().listen(
      (tasks) {
        _retryCount = 0;
        _lastSyncAt = DateTime.now();
        _tasks = _reconcile(tasks);
        syncLog('stream', 'tugas n=${tasks.length}');
        notifyListeners();
      },
      onError: (e) {
        // Realtime is a listener. Its failure must not discard loaded state,
        // but the dead stream has to be re-attached.
        _log('all-tasks stream', e);
        _scheduleResubscribe();
      },
      onDone: _scheduleResubscribe,
    );
  }

  /// Listen to driver's tasks only.
  Future<void> listenToDriverTasks(
    String driverId, {
    bool silent = false,
  }) async {
    _adminMode = false;
    _driverId = driverId;
    _startPolling();
    if (!silent) _setLoading(true);
    final result = await _taskRepository.getDriverTasks(driverId);
    result.when(
      success: (tasks) {
        _tasks = _reconcile(tasks);
        syncLog('muat', 'tugas n=${tasks.length}');
        _isLoading = false;
        _error = null;
        notifyListeners();
      },
      failure: (error) {
        if (!silent) _error = error;
        _isLoading = false;
        notifyListeners();
      },
    );

    _tasksSubscription?.cancel();
    _tasksSubscription = _taskRepository
        .getDriverTasksStream(driverId)
        .listen(
          (tasks) {
            _retryCount = 0;
            _lastSyncAt = DateTime.now();
            _tasks = _reconcile(tasks);
        syncLog('stream', 'tugas n=${tasks.length}');
            notifyListeners();
          },
          onError: (e) {
            _log('driver-tasks stream', e);
            _scheduleResubscribe();
          },
          onDone: _scheduleResubscribe,
        );
  }

  /// Listen to tasks with rejections (Admin notification).
  Future<void> listenToRejectedTasks() async {
    final result = await _taskRepository.getTasksWithRejection();
    result.when(
      success: (tasks) {
        _rejectedTasks = tasks;
        notifyListeners();
      },
      failure: (_) {},
    );

    _rejectedSubscription?.cancel();
    _rejectedSubscription = _taskRepository
        .getTasksWithRejectionStream()
        .listen(
          (tasks) {
            _rejectedTasks = tasks;
            notifyListeners();
          },
          onError: (e) {
            _log('rejected-tasks stream', e);
            _scheduleResubscribe();
          },
          onDone: _scheduleResubscribe,
        );
  }

  /// Listen to a single task (detail view).
  Future<void> listenToTask(String taskId) async {
    _detailTaskId = taskId;
    final result = await _taskRepository.getTask(taskId);
    result.when(
      success: (task) {
        final cur = _selectedTask;
        _selectedTask = (cur != null &&
                cur.taskId == task.taskId &&
                _isStale(task, cur))
            ? cur
            : task;
        notifyListeners();
      },
      failure: (_) {},
    );

    _taskDetailSubscription?.cancel();
    _taskDetailSubscription = _taskRepository
        .getTaskStream(taskId)
        .listen(
          (task) {
            if (task == null) return;
            syncLog('stream', 'detail ${task.taskId} -> ${task.status.name}');
            _applyCommittedTask(task, fromStream: true);
          },
          onError: (e) {
            _log('task-detail stream', e);
            _scheduleResubscribe();
          },
          onDone: _scheduleResubscribe,
        );
  }

  /// Re-attaches every active listener and re-fetches current data without
  /// flashing a spinner. Call when the app returns to the foreground, on
  /// pull-to-refresh, and after a dropped connection.
  Future<void> refreshActive() async {
    _retryTimer?.cancel();
    _retryTimer = null;
    if (_adminMode) {
      await listenToAllTasks(silent: true);
      await listenToRejectedTasks();
    } else if (_driverId != null) {
      await listenToDriverTasks(_driverId!, silent: true);
    }
    if (_detailTaskId != null) {
      await listenToTask(_detailTaskId!);
    }
  }

  /// Safety net: realtime can stall silently (no error, no events). Every 25s
  /// the current data is re-fetched so the screen is never stale for long.
  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 10), (_) => _poll());
  }

  Future<void> _poll() async {
    if (_isActionLoading) return;
    if (_adminMode) {
      final all = await _taskRepository.getAllTasks();
      all.when(
        success: (tasks) {
          _tasks = _reconcile(tasks);
        syncLog('poll', 'tugas n=${tasks.length}');
          _lastSyncAt = DateTime.now();
          notifyListeners();
        },
        failure: (_) {},
      );
      final rejected = await _taskRepository.getTasksWithRejection();
      rejected.when(
        success: (tasks) {
          _rejectedTasks = tasks;
          notifyListeners();
        },
        failure: (_) {},
      );
    } else if (_driverId != null) {
      final mine = await _taskRepository.getDriverTasks(_driverId!);
      mine.when(
        success: (tasks) {
          _tasks = _reconcile(tasks);
        syncLog('poll', 'tugas n=${tasks.length}');
          _lastSyncAt = DateTime.now();
          notifyListeners();
        },
        failure: (_) {},
      );
    }
    if (_detailTaskId != null) {
      final detail = await _taskRepository.getTask(_detailTaskId!);
      detail.when(
        success: (task) {
          final cur = _selectedTask;
          _selectedTask = (cur != null &&
                  cur.taskId == task.taskId &&
                  _isStale(task, cur))
              ? cur
              : (cur != null && cur.taskId == task.taskId
                    ? _withNames(task, cur)
                    : task);
          notifyListeners();
        },
        failure: (_) {},
      );
    }
  }

  /// Retries with a growing delay (2s, 4s, 8s ... max 30s) so a flaky
  /// connection does not hammer the server, and never gives up for good.
  void _scheduleResubscribe() {
    if (_retryTimer != null) return;
    final seconds = (1 << (_retryCount < 4 ? _retryCount + 1 : 5)).clamp(2, 30).toInt();
    _retryCount++;
    _retryTimer = Timer(Duration(seconds: seconds), () {
      _retryTimer = null;
      refreshActive();
    });
  }

  /// Stops all listeners and forgets all data. Call on sign-out so the next
  /// account never sees (or keeps receiving) the previous account's data.
  void reset({bool notify = true}) {
    _tasksSubscription?.cancel();
    _rejectedSubscription?.cancel();
    _taskDetailSubscription?.cancel();
    _tasksSubscription = null;
    _rejectedSubscription = null;
    _taskDetailSubscription = null;
    _retryTimer?.cancel();
    _retryTimer = null;
    _pollTimer?.cancel();
    _pollTimer = null;
    _lastSyncAt = null;
    _retryCount = 0;
    _adminMode = false;
    _driverId = null;
    _detailTaskId = null;
    _tasks = [];
    _rejectedTasks = [];
    _selectedTask = null;
    _isLoading = false;
    _error = null;
    _actionError = null;
    if (notify) notifyListeners();
  }

  // ──────────────────────────────────────────────────────────────────
  // Local state application
  // ──────────────────────────────────────────────────────────────────

  /// Applies a task row to local state.
  ///
  /// When [fromStream] is true the row came from Realtime and is discarded if
  /// it is older than what local state already holds. Without this guard the
  /// stream can replay a pre-mutation row right after a successful mutation,
  /// which is what made the UI appear to "lag" and then show an error.
  /// Terapkan task hasil commit server (mis. selesai kirim foto) langsung
  /// ke UI tanpa menunggu realtime/polling.
  void applyCommitted(Task task) {
    syncLog('lokal', 'commit tugas ${task.taskId} -> ${task.status.name}');
    _applyCommittedTask(task);
  }

  /// Baris dari stream/RPC tidak membawa nama (join). Pertahankan nama yang
  /// sudah diketahui selama id-nya sama, supaya nama tidak hilang sesaat.
  Task _withNames(Task t, Task? old) {
    if (old == null) return t;
    return t.copyWith(
      adminName: t.adminName ?? old.adminName,
      assignedDriverName: t.assignedDriverName ??
          (t.assignedDriverId == old.assignedDriverId
              ? old.assignedDriverName
              : null),
      suggestedDriverName: t.suggestedDriverName ??
          (t.suggestedDriverId == old.suggestedDriverId
              ? old.suggestedDriverName
              : null),
    );
  }

  /// Gabungkan hasil fetch/stream dengan data lokal: data yang lebih baru
  /// (mis. hasil commit barusan) tidak boleh ditimpa data lama.
  List<Task> _reconcile(List<Task> incoming) {
    final local = {for (final t in _tasks) t.taskId: t};
    return incoming.map((t) {
      final old = local[t.taskId];
      if (old == null) return t;
      if (_isStale(t, old)) return old;
      return _withNames(t, old);
    }).toList();
  }

  /// True when [incoming] is an OLDER version of [current].
  ///
  /// Besides `updated_at`, the status order is compared: a task only ever
  /// moves forward (PENDING -> ... -> COMPLETED). A server row that is not
  /// newer by timestamp but is behind in status is an echo from before the
  /// commit (the RPC and the stream can carry the same `updated_at`), and
  /// letting it through is what made accepted tasks flip back to "Menunggu"
  /// and later fail with "Transisi status tidak diizinkan".
  bool _isStale(Task incoming, Task current) {
    if (current.updatedAt.isAfter(incoming.updatedAt)) return true;
    return current.status.index > incoming.status.index &&
        !incoming.updatedAt.isAfter(current.updatedAt);
  }

  void _applyCommittedTask(Task task, {bool fromStream = false}) {
    final index = _tasks.indexWhere((t) => t.taskId == task.taskId);
    final selected = _selectedTask?.taskId == task.taskId
        ? _selectedTask
        : null;
    final known = selected ?? (index >= 0 ? _tasks[index] : null);

    if (fromStream && known != null && _isStale(task, known)) {
      return; // stale echo — a newer committed row is already applied
    }

    // In driver mode, a committed row the driver no longer owns (e.g. rejected
    // task returns PENDING with assigned_driver_id = NULL) must leave the
    // driver's list immediately so stale Terima/Tolak buttons disappear.
    final driverId = _driverId;
    if (driverId != null && task.assignedDriverId != driverId) {
      if (index >= 0) {
        _tasks = [..._tasks]..removeAt(index);
      }
      if (_selectedTask?.taskId == task.taskId) {
        // Keep the detail screen consistent: it shows the rejection state and
        // hides the driver action buttons (assignedDriverId no longer matches).
        _selectedTask = _withNames(task, _selectedTask);
      }
      notifyListeners();
      return;
    }

    if (selected != null) {
      task = _withNames(task, selected);
      _selectedTask = task;
    } else if (index >= 0) {
      task = _withNames(task, _tasks[index]);
    }

    if (index >= 0) {
      final updated = [..._tasks];
      updated[index] = task;
      _tasks = updated;
    } else if (task.taskId.isNotEmpty) {
      // The committed row may arrive before this screen ever loaded it (e.g.
      // a direct mutation from another view). Upsert instead of dropping it.
      _tasks = [task, ..._tasks];
    }

    notifyListeners();
  }

  // ──────────────────────────────────────────────────────────────────
  // Actions — success comes from the server response, nothing else
  // ──────────────────────────────────────────────────────────────────

  /// Create a new task. Returns the committed task, or null on failure.
  Future<Task?> createTask({
    required String taskType,
    required String itemName,
    required String vehicleRequired,
    required String itemSize,
    required String pickupLocation,
    required String destinationLocation,
    required String licensePlate,
    String? assignedDriverId,
    double? itemLengthCm,
    double? itemWidthCm,
    double? itemHeightCm,
    String? notes,
    double? pickupLat,
    double? pickupLng,
    double? destinationLat,
    double? destinationLng,
  }) async {
    _setActionLoading(true);
    _actionError = null;

    final result = await _taskRepository.createTask(
      taskType: taskType,
      itemName: itemName,
      vehicleRequired: vehicleRequired,
      itemSize: itemSize,
      pickupLocation: pickupLocation,
      destinationLocation: destinationLocation,
      licensePlate: licensePlate,
      assignedDriverId: assignedDriverId,
      itemLengthCm: itemLengthCm,
      itemWidthCm: itemWidthCm,
      itemHeightCm: itemHeightCm,
      notes: notes,
      pickupLat: pickupLat,
      pickupLng: pickupLng,
      destinationLat: destinationLat,
      destinationLng: destinationLng,
    );

    _setActionLoading(false);
    return result.when(
      success: (task) {
        _tasks = [task, ..._tasks];
        notifyListeners();
        return task;
      },
      failure: (error) {
        _actionError = error;
        notifyListeners();
        return null;
      },
    );
  }

  /// Admin edits a task that the driver has not accepted yet.
  Future<bool> updateTaskDetails({
    required String taskId,
    required String taskType,
    required String itemName,
    required String vehicleRequired,
    required String itemSize,
    required String pickupLocation,
    required String destinationLocation,
    required String licensePlate,
    double? itemLengthCm,
    double? itemWidthCm,
    double? itemHeightCm,
    String? notes,
    double? pickupLat,
    double? pickupLng,
    double? destinationLat,
    double? destinationLng,
  }) {
    return _mutate(
      () => _taskRepository.updateTaskDetails(
        taskId: taskId,
        taskType: taskType,
        itemName: itemName,
        vehicleRequired: vehicleRequired,
        itemSize: itemSize,
        pickupLocation: pickupLocation,
        destinationLocation: destinationLocation,
        licensePlate: licensePlate,
        itemLengthCm: itemLengthCm,
        itemWidthCm: itemWidthCm,
        itemHeightCm: itemHeightCm,
        notes: notes,
        pickupLat: pickupLat,
        pickupLng: pickupLng,
        destinationLat: destinationLat,
        destinationLng: destinationLng,
      ),
      fallback: 'Gagal menyimpan perubahan tugas.',
    );
  }

  /// Driver accepts task.
  Future<bool> acceptTask({required String taskId}) {
    return _mutate(
      () => _taskRepository.acceptTask(taskId: taskId),
      fallback: 'Gagal menerima tugas.',
    );
  }

  /// Driver rejects task.
  Future<bool> rejectTask({
    required String taskId,
    required String reason,
    String? suggestedDriverId,
  }) {
    return _mutate(
      () => _taskRepository.rejectTask(
        taskId: taskId,
        reason: reason,
        suggestedDriverId: suggestedDriverId,
      ),
      fallback: 'Gagal menolak tugas.',
    );
  }

  /// Admin assigns a driver.
  Future<bool> assignTask({
    required String taskId,
    required String newDriverId,
  }) {
    return _mutate(
      () =>
          _taskRepository.assignTask(taskId: taskId, newDriverId: newDriverId),
      fallback: 'Gagal mengalihkan tugas.',
    );
  }

  /// Driver advances the task status, attaching photo evidence when the
  /// transition requires it. Evidence upload happens before the status RPC and
  /// a failed upload aborts the transition entirely.
  Future<bool> updateTaskStatus({
    required String taskId,
    required TaskStatus newStatus,
    XFile? evidence,
  }) {
    return _mutate(
      () => _taskRepository.updateTaskStatus(
        taskId: taskId,
        newStatus: newStatus,
        evidence: evidence,
      ),
      fallback: 'Gagal memperbarui status tugas.',
    );
  }

  /// Runs one repository mutation and derives success purely from its result.
  ///
  /// There is no await on Realtime, notifications, or any other side effect —
  /// if the server committed, this returns true.
  Future<bool> _mutate(
    Future<Result<Task>> Function() operation, {
    required String fallback,
  }) async {
    // One action at a time: a second tap while the RPC is in flight would
    // send a duplicate transition and the server would reject it as
    // ILLEGAL_TRANSITION even though the first one succeeded.
    if (_isActionLoading) return false;

    _setActionLoading(true);
    _actionError = null;

    final result = await operation();

    _setActionLoading(false);
    return result.when(
      success: (task) {
        _applyCommittedTask(task);
        return true;
      },
      failure: (error) {
        _actionError = error.isEmpty ? fallback : error;
        notifyListeners();
        // The local copy was out of date (e.g. another screen or the admin
        // already moved the task). Pull the real row so the UI catches up.
        if (error.contains('Transisi status tidak diizinkan')) {
          final id = _selectedTask?.taskId ?? _detailTaskId;
          if (id != null) unawaited(refreshTask(id));
        }
        return false;
      },
    );
  }

  /// Fetches the authoritative row for [taskId] and applies it to local
  /// state. Returns the fresh task, or null when it could not be loaded.
  Future<Task?> refreshTask(String taskId) async {
    final result = await _taskRepository.getTask(taskId);
    return result.when(
      success: (task) {
        final index = _tasks.indexWhere((t) => t.taskId == task.taskId);
        final known = index >= 0
            ? _tasks[index]
            : (_selectedTask?.taskId == task.taskId ? _selectedTask : null);
        final fresh = (known != null && _isStale(task, known)) ? known : task;
        _applyCommittedTask(fresh);
        return fresh;
      },
      failure: (_) => null,
    );
  }

  /// Resolves a stored evidence path into a short-lived signed URL so a
  /// private-bucket object can be rendered.
  Future<String?> evidenceUrl(String storagePath) =>
      _taskRepository.getEvidenceSignedUrl(storagePath);

  void clearErrors() {
    _error = null;
    _actionError = null;
    notifyListeners();
  }

  void _setLoading(bool value) {
    _isLoading = value;
    notifyListeners();
  }

  void _setActionLoading(bool value) {
    _isActionLoading = value;
    notifyListeners();
  }

  /// Stream/transport diagnostics. Never user-facing: a realtime problem is
  /// not a mutation failure.
  static void _log(String scope, Object error) {
    // ignore: avoid_print
    print('TaskProvider.$scope error (non-fatal): $error');
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _retryTimer?.cancel();
    _tasksSubscription?.cancel();
    _rejectedSubscription?.cancel();
    _taskDetailSubscription?.cancel();
    super.dispose();
  }
}
