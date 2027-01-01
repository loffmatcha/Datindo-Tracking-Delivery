import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:dispatch_tracking/features/tasks/presentation/task_provider.dart';
import 'package:dispatch_tracking/features/tasks/domain/task_model.dart';
import 'package:dispatch_tracking/features/tasks/presentation/task_detail_screen.dart';
import 'package:dispatch_tracking/features/tasks/presentation/create_task_screen.dart';
import 'package:dispatch_tracking/core/utils/vehicle_icons.dart';
import 'package:dispatch_tracking/core/utils/widgets.dart';
import 'package:dispatch_tracking/app/theme/app_theme.dart';
import 'package:dispatch_tracking/core/utils/app_time.dart';

/// Admin task list screen. By default it shows only tasks that are waiting or
/// in progress; finished tasks appear only when a filter asks for them.
class AdminTaskListScreen extends StatefulWidget {
  const AdminTaskListScreen({super.key});

  /// Lets another screen (the dashboard cards) open this tab with a filter.
  /// Values: 'PENDING', 'ACTIVE', 'COMPLETED', ... (null = nothing requested).
  static final ValueNotifier<String?> requestedFilter = ValueNotifier(null);

  @override
  State<AdminTaskListScreen> createState() => _AdminTaskListScreenState();
}

class _AdminTaskListScreenState extends State<AdminTaskListScreen> {
  String _query = '';
  String _filter = 'OPEN';
  String _datePreset = 'ALL';
  DateTimeRange? _customRange;

  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    AdminTaskListScreen.requestedFilter.addListener(_applyRequestedFilter);
    _applyRequestedFilter(); // a filter may already be waiting
  }

  void _applyRequestedFilter() {
    final f = AdminTaskListScreen.requestedFilter.value;
    if (f == null || !mounted) return;
    AdminTaskListScreen.requestedFilter.value = null;
    setState(() {
      _filter = f;
      _query = '';
      _searchController.clear();
      _datePreset = 'ALL';
      _customRange = null;
    });
  }

  @override
  void dispose() {
    AdminTaskListScreen.requestedFilter.removeListener(_applyRequestedFilter);
    _searchController.dispose();
    super.dispose();
  }

  int get _activeFilterCount =>
      (_filter != 'OPEN' ? 1 : 0) + (_datePreset != 'ALL' ? 1 : 0);

  void _resetFilters() => setState(() {
    _query = '';
    _searchController.clear();
    _filter = 'OPEN';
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
          Text('Filter tugas', style: Theme.of(ctx).textTheme.titleLarge),
          const SizedBox(height: 16),
          const Text('Status', style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final f in _filters)
                ChoiceChip(
                  label: Text(f.$2, style: const TextStyle(fontSize: 14)),
                  selected: _filter == f.$1,
                  onSelected: (_) {
                    setState(() => _filter = f.$1);
                    setSheet(() {});
                  },
                ),
            ],
          ),
          const SizedBox(height: 16),
          const Text(
            'Tanggal dibuat',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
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

  bool get _hasFilter =>
      _query.trim().isNotEmpty || _filter != 'OPEN' || _datePreset != 'ALL';

  static const _filters = <(String, String)>[
    ('OPEN', 'Menunggu & Berjalan'),
    ('PENDING', 'Menunggu'),
    ('ACTIVE', 'Aktif'),
    ('REJECTED', 'Ditolak'),
    ('COMPLETED', 'Selesai'),
    ('ALL', 'Semua (termasuk selesai)'),
  ];

  bool _matchesFilter(Task t) {
    switch (_filter) {
      case 'OPEN':
        return !t.isCompleted;
      case 'PENDING':
        return t.isPending && !t.hasRejection;
      case 'ACTIVE':
        return t.isActive;
      case 'REJECTED':
        return t.hasRejection && t.isPending;
      case 'COMPLETED':
        return t.isCompleted;
      default:
        return true;
    }
  }

  bool _matchesQuery(Task t, String driverName) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return [
      t.displayTitle,
      t.pickupLocation,
      t.destinationLocation,
      t.displayLicensePlate,
      driverName,
    ].any((v) => v.toLowerCase().contains(q));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Consumer<TaskProvider>(
          builder: (context, tp, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Tugas'),
              Text(
                syncLabel(tp.lastSyncAt),
                style: TextStyle(fontSize: AppTheme.typeMeta, color: AppTheme.ink.withValues(alpha: 0.75)),
              ),
            ],
          ),
        ),
        automaticallyImplyLeading: false,
      ),
      body: Consumer<TaskProvider>(
        builder: (context, taskProvider, _) {
          if (taskProvider.isLoading) {
            return const LoadingWidget(message: 'Memuat tugas...');
          }

          if (taskProvider.error != null) {
            return ErrorStateWidget(
              message: taskProvider.error!,
              onRetry: () => taskProvider.listenToAllTasks(),
            );
          }

          if (taskProvider.tasks.isEmpty) {
            return const EmptyStateWidget(
              icon: Icons.assignment_outlined,
              title: 'Belum ada tugas',
              subtitle: 'Tekan tombol "Tugas Baru" untuk membuat tugas pertama',
            );
          }

          final visible = taskProvider.tasks.where((t) {
            final name = driverNameFor(context, t.assignedDriverId);
            return _matchesFilter(t) &&
                _matchesQuery(t, name) &&
                DateFilterBar.inRange(
                  t.createdAt,
                  DateFilterBar.rangeFor(_datePreset, _customRange),
                );
          }).toList();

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
                          hintText: 'Cari barang, alamat, driver',
                          prefixIcon: Icon(Icons.search),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilterButton(
                      count: _activeFilterCount,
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
                        _filter == 'OPEN'
                            ? '${visible.length} tugas menunggu & berjalan'
                            : '${visible.length} dari ${taskProvider.tasks.length} tugas',
                        style: TextStyle(fontSize: 14, color: AppTheme.textMuted),
                      ),
                    ),
                    if (_hasFilter)
                      TextButton.icon(
                        onPressed: _resetFilters,
                        icon: const Icon(Icons.filter_alt_off, size: 18),
                        label: const Text('Hapus filter'),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: visible.isEmpty
                    ? EmptyStateWidget(
                        icon: Icons.search_off,
                        title: _filter == 'OPEN' && !_hasFilter
                            ? 'Tidak ada tugas menunggu atau berjalan'
                            : 'Tidak ada tugas yang cocok',
                        subtitle:
                            'Tugas selesai bisa dilihat lewat Filter > Selesai',
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
                        itemCount: visible.length,
                        itemBuilder: (context, index) =>
                            _TaskCard(task: visible[index]),
                      ),
              ),
            ],
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () {
          Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const CreateTaskScreen()));
        },
        icon: const Icon(Icons.add),
        label: const Text('Tugas Baru'),
      ),
    );
  }
}

class _TaskCard extends StatelessWidget {
  final Task task;

  const _TaskCard({required this.task});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) =>
                  TaskDetailScreen(taskId: task.taskId, isAdmin: true),
            ),
          );
        },
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    vehicleIconFor(task.vehicleRequired),
                    size: 20,
                    color: AppTheme.textMuted,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          task.displayTitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        Text(
                          '${task.displayTaskType} \u2022 ${task.vehicleRequired}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: AppTheme.textMuted),
                        ),
                      ],
                    ),
                  ),
                  StatusBadge(
                    label: task.status.displayName,
                    color: AppTheme.statusColor(task.status.name),
                    icon: AppTheme.statusIcon(task.status.name),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  const Icon(Icons.person_outline, size: 16, color: Colors.grey),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      'Driver: ${(task.assignedDriverName?.trim().isNotEmpty ?? false) ? task.assignedDriverName!.trim() : driverNameFor(context, task.assignedDriverId)}',
                      style: Theme.of(context).textTheme.bodyMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  const Icon(Icons.location_on, size: 16, color: Colors.grey),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      '${task.pickupLocation} → ${task.destinationLocation}',
                      style: Theme.of(context).textTheme.bodyMedium,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  const Icon(
                    Icons.confirmation_number_outlined,
                    size: 16,
                    color: Colors.grey,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      'Plat: ${task.displayLicensePlate}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  if (task.itemSize.isNotEmpty) ...[
                    const SizedBox(width: 12),
                    const Icon(Icons.straighten, size: 16, color: Colors.grey),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        task.formattedDimensions == null
                            ? task.itemSize
                            : '${task.itemSize} (${task.formattedDimensions})',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  const Icon(Icons.access_time, size: 16, color: Colors.grey),
                  const SizedBox(width: 4),
                  Text(
                    AppTime.format(task.createdAt, 'dd MMM yyyy, HH:mm'),
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: AppTheme.textMuted),
                  ),
                ],
              ),
              if (task.hasRejection) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppTheme.warningSoft,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.warning_amber,
                        size: 16,
                        color: AppTheme.warningColor,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Ditolak driver: ${task.rejectionReason}',
                          style: TextStyle(
                            fontSize: 14,
                            color: AppTheme.warningFg,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
