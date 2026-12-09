import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:dispatch_tracking/core/constants/enums.dart';
import 'package:dispatch_tracking/core/errors/result.dart';
import 'package:dispatch_tracking/features/tasks/data/task_repository.dart';
import 'package:dispatch_tracking/features/tasks/domain/task_model.dart';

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
  Future<void> listenToAllTasks() async {
    _setLoading(true);
    final result = await _taskRepository.getAllTasks();
    result.when(
      success: (tasks) {
        _tasks = tasks;
        _isLoading = false;
        _error = null;
        notifyListeners();
      },
      failure: (error) {
        _error = error;
        _isLoading = false;
        notifyListeners();
      },
    );

    _tasksSubscription?.cancel();
    _tasksSubscription = _taskRepository.getAllTasksStream().listen(
      (tasks) {
        _tasks = tasks;
        notifyListeners();
      },
      onError: (e) {
        // Realtime is a listener. Its failure must not discard loaded state.
        _log('all-tasks stream', e);
      },
    );
  }

  /// Listen to driver's tasks only.
  Future<void> listenToDriverTasks(String driverId) async {
    _setLoading(true);
    final result = await _taskRepository.getDriverTasks(driverId);
    result.when(
      success: (tasks) {
        _tasks = tasks;
        _isLoading = false;
        _error = null;
        notifyListeners();
      },
      failure: (error) {
        _error = error;
        _isLoading = false;
        notifyListeners();
      },
    );

    _tasksSubscription?.cancel();
    _tasksSubscription = _taskRepository
        .getDriverTasksStream(driverId)
        .listen(
          (tasks) {
            _tasks = tasks;
            notifyListeners();
          },
          onError: (e) {
            _log('driver-tasks stream', e);
          },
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
          },
        );
  }

  /// Listen to a single task (detail view).
  Future<void> listenToTask(String taskId) async {
    final result = await _taskRepository.getTask(taskId);
    result.when(
      success: (task) {
        _selectedTask = task;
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
            _applyCommittedTask(task, fromStream: true);
          },
          onError: (e) {
            _log('task-detail stream', e);
          },
        );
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
  void _applyCommittedTask(Task task, {bool fromStream = false}) {
    if (fromStream) {
      final current = _selectedTask;
      if (current != null &&
          current.taskId == task.taskId &&
          task.updatedAt.isBefore(current.updatedAt)) {
        return; // stale echo — a newer committed row is already applied
      }
    }

    if (_selectedTask?.taskId == task.taskId) {
      _selectedTask = task;
    }

    final index = _tasks.indexWhere((t) => t.taskId == task.taskId);
    if (index >= 0) {
      final updated = [..._tasks];
      updated[index] = task;
      _tasks = updated;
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
        return false;
      },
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
    _tasksSubscription?.cancel();
    _rejectedSubscription?.cancel();
    _taskDetailSubscription?.cancel();
    super.dispose();
  }
}
