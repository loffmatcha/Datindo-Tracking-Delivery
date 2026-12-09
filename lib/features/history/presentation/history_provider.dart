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

  HistoryProvider({required HistoryRepository historyRepository})
      : _historyRepository = historyRepository;

  List<TaskHistory> get historyEntries => _historyEntries;
  bool get isLoading => _isLoading;
  String? get error => _error;

  /// Listen to all history (Admin).
  void listenToAllHistory() {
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
      },
    );
  }

  /// Listen to task-specific history.
  void listenToTaskHistory(String taskId) {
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
      },
    );
  }

  /// Listen to driver's history.
  void listenToDriverHistory(String driverId) {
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
    _subscription?.cancel();
    super.dispose();
  }
}
