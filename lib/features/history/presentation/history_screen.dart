import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import 'package:dispatch_tracking/features/auth/presentation/auth_provider.dart';
import 'package:dispatch_tracking/features/history/presentation/history_provider.dart';
import 'package:dispatch_tracking/features/history/domain/task_history_model.dart';
import 'package:dispatch_tracking/core/utils/widgets.dart';
import 'package:dispatch_tracking/app/theme/app_theme.dart';

/// History screen — shows all history for Admin, personal for Driver.
class HistoryScreen extends StatefulWidget {
  final bool isAdmin;

  const HistoryScreen({super.key, required this.isAdmin});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  @override
  void initState() {
    super.initState();
    final historyProvider = context.read<HistoryProvider>();
    if (widget.isAdmin) {
      historyProvider.listenToAllHistory();
    } else {
      final auth = context.read<AuthProvider>();
      historyProvider.listenToDriverHistory(auth.userId);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isAdmin ? 'Semua Riwayat' : 'Riwayat Saya'),
      ),
      body: Consumer<HistoryProvider>(
        builder: (context, historyProvider, _) {
          if (historyProvider.isLoading) {
            return const LoadingWidget(message: 'Memuat riwayat...');
          }

          if (historyProvider.error != null) {
            return ErrorStateWidget(
              message: historyProvider.error!,
              onRetry: () {
                if (widget.isAdmin) {
                  historyProvider.listenToAllHistory();
                } else {
                  final auth = context.read<AuthProvider>();
                  historyProvider.listenToDriverHistory(auth.userId);
                }
              },
            );
          }

          if (historyProvider.historyEntries.isEmpty) {
            return const EmptyStateWidget(
              icon: Icons.history,
              title: 'Belum ada riwayat',
              subtitle: 'Riwayat aktivitas akan muncul di sini',
            );
          }

          return ListView.builder(
            padding: const EdgeInsets.all(12),
            itemCount: historyProvider.historyEntries.length,
            itemBuilder: (context, index) {
              final entry = historyProvider.historyEntries[index];
              return _HistoryCard(entry: entry);
            },
          );
        },
      ),
    );
  }
}

class _HistoryCard extends StatelessWidget {
  final TaskHistory entry;
  const _HistoryCard({required this.entry});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: _actionColor(entry.action).withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(
                _actionIcon(entry.action),
                color: _actionColor(entry.action),
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.action.displayName,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                  if (entry.reason != null && entry.reason!.isNotEmpty)
                    Text(
                      entry.reason!,
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.grey[600],
                      ),
                    ),
                  if (entry.fromStatus != null && entry.toStatus != null)
                    Row(
                      children: [
                        StatusBadge(
                          label: entry.fromStatus!.displayName,
                          color: AppTheme.statusColor(entry.fromStatus!.name),
                        ),
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 8),
                          child: Icon(Icons.arrow_forward, size: 14),
                        ),
                        StatusBadge(
                          label: entry.toStatus!.displayName,
                          color: AppTheme.statusColor(entry.toStatus!.name),
                        ),
                      ],
                    ),
                  const SizedBox(height: 4),
                  Text(
                    DateFormat('dd MMM yyyy, HH:mm:ss').format(entry.createdAt),
                    style: TextStyle(
                      fontSize: 11,
                      color: Colors.grey[500],
                    ),
                  ),
                  Text(
                    'Task: ${entry.taskId.substring(0, entry.taskId.length > 8 ? 8 : entry.taskId.length)}...',
                    style: TextStyle(
                      fontSize: 11,
                      color: Colors.grey[500],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Color _actionColor(dynamic action) {
    final name = action.toString().split('.').last;
    switch (name) {
      case 'TASK_CREATED':
        return AppTheme.primaryColor;
      case 'ASSIGNED':
        return AppTheme.acceptedColor;
      case 'TASK_REJECTED':
        return AppTheme.errorColor;
      case 'REPLACEMENT_SUGGESTED':
        return AppTheme.warningColor;
      case 'TASK_REASSIGNED':
        return AppTheme.primaryLight;
      case 'TASK_ACCEPTED':
        return AppTheme.successColor;
      case 'STATUS_UPDATED':
        return AppTheme.onTheWayColor;
      case 'TASK_COMPLETED':
        return AppTheme.completedColor;
      default:
        return Colors.grey;
    }
  }

  IconData _actionIcon(dynamic action) {
    final name = action.toString().split('.').last;
    switch (name) {
      case 'TASK_CREATED':
        return Icons.add_circle;
      case 'ASSIGNED':
        return Icons.person_add;
      case 'TASK_REJECTED':
        return Icons.cancel;
      case 'REPLACEMENT_SUGGESTED':
        return Icons.swap_horiz;
      case 'TASK_REASSIGNED':
        return Icons.assignment_return;
      case 'TASK_ACCEPTED':
        return Icons.check_circle;
      case 'STATUS_UPDATED':
        return Icons.update;
      case 'TASK_COMPLETED':
        return Icons.done_all;
      default:
        return Icons.info;
    }
  }
}
