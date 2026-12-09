import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:dispatch_tracking/core/errors/result.dart';
import 'package:dispatch_tracking/features/history/domain/task_history_model.dart';

/// Repository for task history (audit trail) operations (Supabase).
class HistoryRepository {
  final SupabaseClient _supabase;

  HistoryRepository({SupabaseClient? supabase})
      : _supabase = supabase ?? Supabase.instance.client;

  /// Get all history entries (Admin only).
  Stream<List<TaskHistory>> getAllHistoryStream() {
    return _supabase
        .from('task_history')
        .stream(primaryKey: ['id'])
        .order('created_at', ascending: false)
        .map((list) => list.map((doc) => TaskHistory.fromJson(doc)).toList());
  }

  /// Get history for a specific task.
  Stream<List<TaskHistory>> getTaskHistoryStream(String taskId) {
    return _supabase
        .from('task_history')
        .stream(primaryKey: ['id'])
        .eq('task_id', taskId)
        .order('created_at', ascending: true)
        .map((list) => list.map((doc) => TaskHistory.fromJson(doc)).toList());
  }

  /// Get history entries where the driver was the actor or related.
  Stream<List<TaskHistory>> getDriverHistoryStream(String driverId) {
    return _supabase
        .from('task_history')
        .stream(primaryKey: ['id'])
        .eq('actor_id', driverId)
        .order('created_at', ascending: false)
        .map((list) => list.map((doc) => TaskHistory.fromJson(doc)).toList());
  }

  /// Get history by task IDs (for driver's task history).
  Future<Result<List<TaskHistory>>> getHistoryByTaskIds(List<String> taskIds) async {
    if (taskIds.isEmpty) return Result.success([]);

    try {
      final response = await _supabase
          .from('task_history')
          .select('*, actor:actor_id(name), related_driver:related_driver_id(users(name))')
          .inFilter('task_id', taskIds)
          .order('created_at', ascending: false);

      final allHistory = response.map((doc) => TaskHistory.fromJson(doc)).toList();
      return Result.success(allHistory);
    } catch (e) {
      return Result.failure('Gagal memuat riwayat.');
    }
  }
}
