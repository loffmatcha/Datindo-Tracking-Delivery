import 'package:flutter/material.dart';
import 'package:dispatch_tracking/core/constants/enums.dart';
import 'package:dispatch_tracking/features/tasks/presentation/task_provider.dart';
import 'package:provider/provider.dart';
import 'package:dispatch_tracking/core/utils/app_time.dart';
import 'package:dispatch_tracking/features/auth/presentation/auth_provider.dart';
import 'package:dispatch_tracking/features/history/presentation/history_provider.dart';
import 'package:dispatch_tracking/features/history/domain/task_history_model.dart';
import 'package:dispatch_tracking/core/utils/widgets.dart';
import 'package:dispatch_tracking/features/tasks/domain/task_model.dart';
import 'package:dispatch_tracking/app/theme/app_theme.dart';
import 'package:dispatch_tracking/features/tasks/presentation/task_detail_screen.dart';
import 'package:dispatch_tracking/features/drivers/presentation/driver_provider.dart';

/// History screen — shows all history for Admin, personal for Driver.
class HistoryScreen extends StatefulWidget {
  final bool isAdmin;
  final bool embedded;

  const HistoryScreen({super.key, required this.isAdmin, this.embedded = false});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  String _datePreset = 'ALL';
  DateTimeRange? _customRange;
  final Set<String> _expandedTaskIds = <String>{};

  void _toggleTask(String taskId) {
    setState(() {
      if (!_expandedTaskIds.add(taskId)) _expandedTaskIds.remove(taskId);
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _resetFilters() => setState(() {
    _query = '';
    _searchController.clear();
    _datePreset = 'ALL';
    _customRange = null;
  });

  void _openFilters() {
    showFilterSheet(
      context,
      builder: (ctx, setSheet) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Filter riwayat', style: Theme.of(ctx).textTheme.titleLarge),
          const SizedBox(height: 16),
          const Text('Tanggal', style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          DateFilterBar(
            wrap: true,
            preset: _datePreset,
            custom: _customRange,
            onChanged: (preset, range) {
              setState(() {
                _datePreset = preset;
                _customRange = range;
              });
              setSheet(() {});
            },
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              TextButton(
                onPressed: () {
                  _resetFilters();
                  setSheet(() {});
                },
                child: const Text('Atur ulang'),
              ),
              const Spacer(),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Tampilkan hasil'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  bool _matches(TaskHistory e, Map<String, Task> tasks) {
    if (!DateFilterBar.inRange(
      e.createdAt,
      DateFilterBar.rangeFor(_datePreset, _customRange),
    )) {
      return false;
    }
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    final t = tasks[e.taskId];
    return [
      e.action.displayName,
      e.reason ?? '',
      e.actorName ?? '',
      e.relatedDriverName ?? '',
      t?.displayTitle ?? '',
      t?.pickupLocation ?? '',
      t?.destinationLocation ?? '',
      t?.displayLicensePlate ?? '',
    ].any((v) => v.toLowerCase().contains(q));
  }

  @override
  void initState() {
    super.initState();
    _listen();
  }

  void _listen() {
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
        automaticallyImplyLeading: !widget.embedded,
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

          final taskMap = {
            for (final t in context.watch<TaskProvider>().tasks)
              t.taskId: t,
          };
          final visible = historyProvider.historyEntries
              .where((e) => _matches(e, taskMap))
              .toList();
          final hasFilter = _query.trim().isNotEmpty || _datePreset != 'ALL';
          final allGroups = widget.isAdmin
              ? const <_TaskHistoryGroup>[]
              : _groupHistoryByTask(historyProvider.historyEntries);
          final visibleGroups = widget.isAdmin
              ? allGroups
              : _groupHistoryByTask(visible);

          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _searchController,
                        onChanged: (v) => setState(() => _query = v),
                        decoration: const InputDecoration(
                          hintText: 'Cari barang, alamat, nama',
                          prefixIcon: Icon(Icons.search),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilterButton(
                      count: _datePreset != 'ALL' ? 1 : 0,
                      onPressed: _openFilters,
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.isAdmin
                            ? '${visible.length} dari ${historyProvider.historyEntries.length} catatan'
                            : hasFilter
                            ? '${visibleGroups.length} dari ${allGroups.length} tugas'
                            : '${allGroups.length} tugas',
                        style: TextStyle(fontSize: 14, color: AppTheme.textMuted),
                      ),
                    ),
                    if (hasFilter)
                      TextButton.icon(
                        onPressed: _resetFilters,
                        icon: const Icon(Icons.filter_alt_off, size: 18),
                        label: const Text('Hapus filter'),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: widget.isAdmin
                    ? (visible.isEmpty
                          ? const EmptyStateWidget(
                              icon: Icons.search_off,
                              title: 'Tidak ada catatan yang cocok',
                              subtitle:
                                  'Ubah kata pencarian atau rentang tanggal',
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.all(12),
                              itemCount: visible.length,
                              itemBuilder: (context, index) =>
                                  _HistoryCard(
                                    entry: visible[index],
                                    isAdmin: widget.isAdmin,
                                    onReturn: () {
                                      if (mounted) _listen();
                                    },
                                  ),
                            ))
                    : (visibleGroups.isEmpty
                          ? const EmptyStateWidget(
                              icon: Icons.search_off,
                              title: 'Tidak ada tugas yang cocok',
                              subtitle:
                                  'Ubah kata pencarian atau rentang tanggal',
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.all(12),
                              itemCount: visibleGroups.length,
                              itemBuilder: (context, index) {
                                final group = visibleGroups[index];
                                return _DriverTaskHistoryCard(
                                  group: group,
                                  task: taskMap[group.taskId],
                                  expanded: _expandedTaskIds.contains(
                                    group.taskId,
                                  ),
                                  onToggle: () => _toggleTask(group.taskId),
                                );
                              },
                            )),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _HistoryCard extends StatelessWidget {
  final TaskHistory entry;
  final bool isAdmin;
  final VoidCallback onReturn;
  const _HistoryCard({
    required this.entry,
    required this.isAdmin,
    required this.onReturn,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () async {
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) =>
                  TaskDetailScreen(taskId: entry.taskId, isAdmin: isAdmin),
            ),
          );
          // Detail memakai listener riwayat per-tugas; pulihkan daftar ini.
          onReturn();
        },
        child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: _historyActionColor(
                  entry.action,
                ).withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(
                _historyActionIcon(entry.action),
                color: _historyActionColor(entry.action),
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
                    style: Theme.of(context).textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  if (entry.reason != null && entry.reason!.isNotEmpty)
                    Text(
                      entry.reason!,
                      style: TextStyle(fontSize: 14, color: AppTheme.textMuted),
                    ),
                  if (entry.fromStatus != null && entry.toStatus != null)
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      runSpacing: 4,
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
                    AppTime.format(entry.createdAt, 'dd MMM yyyy, HH:mm'),
                    style: TextStyle(fontSize: AppTheme.typeMeta, color: AppTheme.textMuted),
                  ),
                  Text(
                    'Tugas: ${_taskTitle(context)}'
                    '${_actor(context) != null ? ' • Oleh: ${_actor(context)}' : ''}',
                    style: TextStyle(fontSize: 14, color: AppTheme.textMuted),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, color: Colors.grey),
          ],
        ),
      ),
      ),
    );
  }

  String? _actor(BuildContext context) {
    if (entry.actorName != null && entry.actorName!.isNotEmpty) {
      return entry.actorName;
    }
    if (entry.actorId == context.read<AuthProvider>().userId) return 'Anda';
    for (final d in context.read<DriverProvider>().drivers) {
      if (d.id == entry.actorId && (d.name ?? '').isNotEmpty) return d.name;
    }
    return null;
  }

  String _taskTitle(BuildContext context) {
    final tasks = context.read<TaskProvider>().tasks;
    for (final t in tasks) {
      if (t.taskId == entry.taskId) return t.displayTitle;
    }
    return 'tugas lama';
  }
}

/// One task's history events, newest first.
class _TaskHistoryGroup {
  _TaskHistoryGroup({required this.taskId, required this.entries})
    : assert(entries.isNotEmpty);

  final String taskId;
  final List<TaskHistory> entries;

  DateTime get latestAt => entries.first.createdAt;
}

List<_TaskHistoryGroup> _groupHistoryByTask(List<TaskHistory> entries) {
  final byTask = <String, List<TaskHistory>>{};
  for (final entry in entries) {
    byTask.putIfAbsent(entry.taskId, () => []).add(entry);
  }
  final groups = byTask.entries
      .map((e) {
        final sorted = [...e.value]
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        return _TaskHistoryGroup(taskId: e.key, entries: sorted);
      })
      .toList()
    ..sort((a, b) => b.latestAt.compareTo(a.latestAt));
  return groups;
}

/// Compact per-task history card for drivers. Expanding reveals the timeline.
class _DriverTaskHistoryCard extends StatelessWidget {
  const _DriverTaskHistoryCard({
    required this.group,
    required this.task,
    required this.expanded,
    required this.onToggle,
  });

  final _TaskHistoryGroup group;
  final Task? task;
  final bool expanded;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final latest = group.entries.first;
    final status = task?.status ?? latest.toStatus;
    final color = status != null
        ? AppTheme.statusColor(status.name)
        : AppTheme.primaryColor;
    final icon = status != null
        ? AppTheme.statusIcon(status.name)
        : Icons.assignment_outlined;
    final title = task?.displayTitle ?? 'Tugas';
    final activityLabel = group.entries.length == 1
        ? '1 aktivitas'
        : '${group.entries.length} aktivitas';

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onToggle,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(icon, color: color, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (status != null) ...[
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              Icon(
                                AppTheme.statusIcon(status.name),
                                size: 16,
                                color: color,
                              ),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  status.displayName,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: color,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 4),
                        Text(
                          '$activityLabel • '
                          '${AppTime.format(latest.createdAt, 'dd MMM yyyy, HH:mm')}',
                          style: TextStyle(
                            fontSize: AppTheme.typeMeta,
                            color: AppTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    expanded ? Icons.expand_less : Icons.expand_more,
                    color: AppTheme.textMuted,
                  ),
                ],
              ),
              if (expanded) ...[
                const Divider(height: 24),
                for (final entry in group.entries.reversed)
                  _HistoryTimelineTile(entry: entry),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _HistoryTimelineTile extends StatelessWidget {
  const _HistoryTimelineTile({required this.entry});

  final TaskHistory entry;

  @override
  Widget build(BuildContext context) {
    final color = _historyActionColor(entry.action);
    final statusLine =
        entry.fromStatus != null && entry.toStatus != null
        ? '${entry.fromStatus!.displayName} → ${entry.toStatus!.displayName}'
        : entry.toStatus?.displayName;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(_historyActionIcon(entry.action), size: 15, color: color),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.action.displayName,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (statusLine != null)
                  Text(
                    statusLine,
                    style: TextStyle(fontSize: AppTheme.typeMeta, color: AppTheme.textMuted),
                  ),
                if (entry.reason != null && entry.reason!.trim().isNotEmpty)
                  Text(
                    entry.reason!.trim(),
                    style: TextStyle(fontSize: AppTheme.typeMeta, color: AppTheme.textMuted),
                  ),
                const SizedBox(height: 4),
                Text(
                  AppTime.format(entry.createdAt, 'dd MMM yyyy, HH:mm'),
                  style: TextStyle(fontSize: 12, color: AppTheme.textMuted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Color _historyActionColor(TaskAction action) {
  switch (action) {
    case TaskAction.TASK_CREATED:
      return AppTheme.primaryColor;
    case TaskAction.ASSIGNED:
      return AppTheme.acceptedColor;
    case TaskAction.TASK_REJECTED:
      return AppTheme.errorColor;
    case TaskAction.REPLACEMENT_SUGGESTED:
      return AppTheme.warningColor;
    case TaskAction.TASK_REASSIGNED:
      return AppTheme.primaryLight;
    case TaskAction.TASK_ACCEPTED:
      return AppTheme.successColor;
    case TaskAction.STATUS_UPDATED:
      return AppTheme.onTheWayColor;
    case TaskAction.TASK_COMPLETED:
      return AppTheme.completedColor;
    case TaskAction.PICKUP_PROOF:
    case TaskAction.DELIVERY_PROOF:
      return AppTheme.primaryColor;
  }
}

IconData _historyActionIcon(TaskAction action) {
  switch (action) {
    case TaskAction.TASK_CREATED:
      return Icons.add_circle;
    case TaskAction.ASSIGNED:
      return Icons.person_add;
    case TaskAction.TASK_REJECTED:
      return Icons.cancel;
    case TaskAction.REPLACEMENT_SUGGESTED:
      return Icons.swap_horiz;
    case TaskAction.TASK_REASSIGNED:
      return Icons.assignment_return;
    case TaskAction.TASK_ACCEPTED:
      return Icons.check_circle;
    case TaskAction.STATUS_UPDATED:
      return Icons.update;
    case TaskAction.TASK_COMPLETED:
      return Icons.done_all;
    case TaskAction.PICKUP_PROOF:
      return Icons.camera_alt;
    case TaskAction.DELIVERY_PROOF:
      return Icons.camera_alt;
  }
}
