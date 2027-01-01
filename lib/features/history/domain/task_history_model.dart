import 'package:dispatch_tracking/core/constants/enums.dart';
import 'package:dispatch_tracking/core/utils/app_time.dart';

/// Task history entry — audit trail for task lifecycle events.
class TaskHistory {
  final String historyId;
  final String taskId;
  final String actorId;
  final TaskAction action;
  final TaskStatus? fromStatus;
  final TaskStatus? toStatus;
  final String? reason;
  final String? relatedDriverId;
  final DateTime createdAt;

  // Joined fields for display
  final String? actorName;
  final String? relatedDriverName;

  const TaskHistory({
    required this.historyId,
    required this.taskId,
    required this.actorId,
    required this.action,
    this.fromStatus,
    this.toStatus,
    this.reason,
    this.relatedDriverId,
    required this.createdAt,
    this.actorName,
    this.relatedDriverName,
  });

  factory TaskHistory.fromJson(Map<String, dynamic> json) {
    return TaskHistory(
      historyId: json['id'] ?? '',
      taskId: json['task_id'] ?? '',
      actorId: json['actor_id'] ?? '',
      action: TaskAction.fromString(json['action'] ?? 'TASK_CREATED'),
      fromStatus: json['from_status'] != null
          ? TaskStatus.fromString(json['from_status'])
          : null,
      toStatus: json['to_status'] != null
          ? TaskStatus.fromString(json['to_status'])
          : null,
      reason: json['reason'],
      relatedDriverId: json['related_driver_id'],
      createdAt: json['created_at'] != null
          ? DateTime.parse(json['created_at'])
          : DateTime.now(),

      // Supabase joins + deletion snapshots keep the name readable.
      actorName: json['actor'] != null
          ? json['actor']['name']
          : (json['actorName'] ?? json['actor_name']),
      relatedDriverName: json['related_driver'] != null
          ? json['related_driver']['users']['name']
          : (json['relatedDriverName'] ?? json['related_driver_name']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'task_id': taskId,
      'actor_id': actorId,
      'action': action.name,
      'from_status': fromStatus?.name,
      'to_status': toStatus?.name,
      'reason': reason,
      'related_driver_id': relatedDriverId,
      'created_at': AppTime.toUtcIso(createdAt),
    };
  }
}
