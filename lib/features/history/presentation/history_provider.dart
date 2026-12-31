import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:dispatch_tracking/features/history/data/history_repository.dart';
import 'package:dispatch_tracking/features/history/domain/task_history_model.dart';

/// History state provider.
class HistoryProvider extends ChangeNotifier {
  final HistoryRepository _historyRepository;

  List<TaskHistory> _historyEntries = [];
  bool _isLoading = false;
  String? _error;
  StreamSubscription? _subscription;
  void Function()? _relisten;
  Timer? _retryTimer;

  HistoryProvider({required HistoryRepository historyRepository})
      : _historyRepository = historyRepository;

  List<TaskHistory> get historyEntries => _historyEntries;
  bool get isLoading => _isLoading;
  String? get error => _error;

  /// Listen to all history (Admin).
  void listenToAllHistory() {
    _relisten = () => listenToAllHistory();
    _setLoading(true);
    _subscription?.cancel();
    _subscription = _historyRepository.getAllHistoryStream().listen(
      (entries) {
        _historyEntries = entries;
        _isLoading = false;
        _error = null;
        notifyListeners();
      },
      onError: (e) {
        _error = 'Gagal memuat riwayat.';
        _isLoading = false;
        notifyListeners();
        _scheduleRetry();
      },
    );
  }

  /// Listen to task-specific history.
  void listenToTaskHistory(String taskId) {
    _relisten = () => listenToTaskHistory(taskId);
    _setLoading(true);
    _subscription?.cancel();
    _subscription = _historyRepository.getTaskHistoryStream(taskId).listen(
      (entries) {
        _historyEntries = entries;
        _isLoading = false;
        _error = null;
        notifyListeners();
      },
      onError: (e) {
        _error = 'Gagal memuat riwayat tugas.';
        _isLoading = false;
        notifyListeners();
        _scheduleRetry();
      },
    );
  }

  /// Listen to driver's history.
  void listenToDriverHistory(String driverId) {
    _relisten = () => listenToDriverHistory(driverId);
    _setLoading(true);
    _subscription?.cancel();
    _subscription = _historyRepository.getDriverHistoryStream(driverId).listen(
      (entries) {
        _historyEntries = entries;
        _isLoading = false;
        _error = null;
        notifyListeners();
      },
      onError: (e) {
        _error = 'Gagal memuat riwayat.';
        _isLoading = false;
        notifyListeners();
        _scheduleRetry();
      },
    );
  }

  /// Load history by task IDs.
  Future<void> loadHistoryByTaskIds(List<String> taskIds) async {
    _setLoading(true);
    final result = await _historyRepository.getHistoryByTaskIds(taskIds);
    result.when(
      success: (entries) {
        _historyEntries = entries;
        _error = null;
      },
      failure: (error) {
        _error = error;
      },
    );
    _setLoading(false);
  }

  /// Re-attaches the last history listener (resume / connection recovery).
  void refresh() {
    _retryTimer?.cancel();
    _retryTimer = null;
    _relisten?.call();
  }

  void _scheduleRetry() {
    if (_retryTimer != null) return;
    _retryTimer = Timer(const Duration(seconds: 5), () {
      _retryTimer = null;
      _relisten?.call();
    });
  }

  /// Stops listeners and clears data (call on sign-out).
  void reset({bool notify = true}) {
    _subscription?.cancel();
    _subscription = null;
    _retryTimer?.cancel();
    _retryTimer = null;
    _relisten = null;
    _historyEntries = [];
    _isLoading = false;
    _error = null;
    if (notify) notifyListeners();
  }

  void clearError() {
    _error = null;
    notifyListeners();
  }

  void _setLoading(bool value) {
    _isLoading = value;
    notifyListeners();
  }

  @override
  void dispose() {
    _retryTimer?.cancel();
    _subscription?.cancel();
    super.dispose();
  }
}
