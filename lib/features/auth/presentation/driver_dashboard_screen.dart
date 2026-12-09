import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:dispatch_tracking/features/auth/presentation/auth_provider.dart';
import 'package:dispatch_tracking/features/tasks/presentation/task_provider.dart';
import 'package:dispatch_tracking/features/drivers/presentation/driver_provider.dart';
import 'package:dispatch_tracking/features/tracking/presentation/tracking_provider.dart';
import 'package:dispatch_tracking/features/tasks/domain/task_model.dart';
import 'package:dispatch_tracking/features/tasks/presentation/task_detail_screen.dart';
import 'package:dispatch_tracking/features/history/presentation/history_screen.dart';
import 'package:dispatch_tracking/core/utils/vehicle_icons.dart';
import 'package:dispatch_tracking/core/utils/widgets.dart';
import 'package:dispatch_tracking/core/constants/enums.dart';
import 'package:dispatch_tracking/app/theme/app_theme.dart';
import 'package:intl/intl.dart';

/// Driver dashboard screen.
class DriverDashboardScreen extends StatefulWidget {
  const DriverDashboardScreen({super.key});

  @override
  State<DriverDashboardScreen> createState() => _DriverDashboardScreenState();
}

class _DriverDashboardScreenState extends State<DriverDashboardScreen> {
  @override
  void initState() {
    super.initState();
    final auth = context.read<AuthProvider>();
    final taskProvider = context.read<TaskProvider>();
    final driverProvider = context.read<DriverProvider>();

    taskProvider.listenToDriverTasks(auth.userId);
    driverProvider.loadDrivers();

    // Start tracking if there's an active task
    _checkAndStartTracking();
  }

  Future<void> _checkAndStartTracking() async {
    final taskProvider = context.read<TaskProvider>();
    final trackingProvider = context.read<TrackingProvider>();
    final auth = context.read<AuthProvider>();

    // Check if there's any active task (ACCEPTED, ON_THE_WAY, PICKED_UP)
    final activeTasks = taskProvider.tasks
        .where(
          (t) =>
              t.status == TaskStatus.ACCEPTED ||
              t.status == TaskStatus.ON_THE_WAY ||
              t.status == TaskStatus.PICKED_UP,
        )
        .toList();

    if (activeTasks.isNotEmpty) {
      trackingProvider.startTracking(auth.userId);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Dashboard Driver'),
        actions: [
          // Online/Offline toggle
          Consumer<DriverProvider>(
            builder: (context, dp, _) {
              final currentDriver = dp.drivers
                  .where((d) => d.id == auth.userId)
                  .firstOrNull;
              final isOnline = currentDriver?.isOnline ?? false;

              return Row(
                children: [
                  Text(
                    isOnline ? 'Online' : 'Offline',
                    style: TextStyle(
                      fontSize: 12,
                      color: isOnline ? Colors.greenAccent : Colors.white70,
                    ),
                  ),
                  Switch(
                    value: isOnline,
                    onChanged: (value) {
                      dp.updateOnlineStatus(auth.userId, value);
                    },
                    activeColor: Colors.greenAccent,
                  ),
                ],
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.history),
            tooltip: 'Riwayat',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const HistoryScreen(isAdmin: false),
                ),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: 'Keluar',
            onPressed: () async {
              final confirmed = await showConfirmDialog(
                context,
                title: 'Keluar',
                message: 'Apakah Anda yakin ingin keluar?',
              );
              if (confirmed && context.mounted) {
                // Stop tracking before logout
                context.read<TrackingProvider>().stopTracking();
                context.read<AuthProvider>().signOut();
              }
            },
          ),
        ],
      ),
      body: Consumer<TaskProvider>(
        builder: (context, taskProvider, _) {
          if (taskProvider.isLoading) {
            return const LoadingWidget(message: 'Memuat tugas...');
          }

          if (taskProvider.error != null) {
            return ErrorStateWidget(
              message: taskProvider.error!,
              onRetry: () => taskProvider.listenToDriverTasks(auth.userId),
            );
          }

          // Separate tasks by status
          final pendingTasks = taskProvider.tasks
              .where((t) => t.status == TaskStatus.PENDING)
              .toList();
          final activeTasks = taskProvider.tasks
              .where((t) => t.isActive)
              .toList();
          final completedTasks = taskProvider.tasks
              .where((t) => t.status == TaskStatus.COMPLETED)
              .toList();

          if (taskProvider.tasks.isEmpty) {
            return const EmptyStateWidget(
              icon: Icons.assignment_outlined,
              title: 'Belum ada tugas',
              subtitle: 'Tugas yang ditugaskan kepada Anda akan muncul di sini',
            );
          }

          return RefreshIndicator(
            onRefresh: () async {
              taskProvider.listenToDriverTasks(auth.userId);
            },
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                // Welcome
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 24,
                          backgroundColor: AppTheme.primaryColor,
                          child: const Icon(Icons.person, color: Colors.white),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Halo,',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                              Text(
                                auth.currentUser?.name ?? 'Driver',
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.bold),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),

                // Pending tasks (needs action)
                if (pendingTasks.isNotEmpty) ...[
                  _SectionHeader(
                    title: 'Menunggu Konfirmasi',
                    count: pendingTasks.length,
                    color: AppTheme.pendingColor,
                  ),
                  ...pendingTasks.map((task) => _DriverTaskCard(task: task)),
                  const SizedBox(height: 16),
                ],

                // Active tasks
                if (activeTasks.isNotEmpty) ...[
                  _SectionHeader(
                    title: 'Tugas Aktif',
                    count: activeTasks.length,
                    color: AppTheme.acceptedColor,
                  ),
                  ...activeTasks.map((task) => _DriverTaskCard(task: task)),
                  const SizedBox(height: 16),
                ],

                // Completed tasks (latest 5)
                if (completedTasks.isNotEmpty) ...[
                  _SectionHeader(
                    title: 'Selesai',
                    count: completedTasks.length,
                    color: AppTheme.completedColor,
                  ),
                  ...completedTasks
                      .take(5)
                      .map((task) => _DriverTaskCard(task: task)),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final int count;
  final Color color;

  const _SectionHeader({
    required this.title,
    required this.count,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              '$count',
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DriverTaskCard extends StatelessWidget {
  final Task task;
  const _DriverTaskCard({required this.task});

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
                  TaskDetailScreen(taskId: task.taskId, isAdmin: false),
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
                    color: Colors.grey[700],
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          task.displayTitle,
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        Text(
                          '${task.displayTaskType} \u2022 ${task.vehicleRequired}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: Colors.grey[600]),
                        ),
                      ],
                    ),
                  ),
                  StatusBadge(
                    label: task.status.displayName,
                    color: AppTheme.statusColor(task.status.name),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(Icons.location_on, size: 16, color: Colors.grey[600]),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      '${task.pickupLocation} → ${task.destinationLocation}',
                      style: Theme.of(context).textTheme.bodySmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Icon(
                    Icons.confirmation_number_outlined,
                    size: 16,
                    color: Colors.grey[600],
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
                    Icon(Icons.straighten, size: 16, color: Colors.grey[600]),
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
                  Icon(Icons.access_time, size: 16, color: Colors.grey[600]),
                  const SizedBox(width: 4),
                  Text(
                    DateFormat('dd MMM yyyy, HH:mm').format(task.createdAt),
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: Colors.grey[600]),
                  ),
                ],
              ),
              // Quick action for pending tasks
              if (task.isPending) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => TaskDetailScreen(
                                taskId: task.taskId,
                                isAdmin: false,
                              ),
                            ),
                          );
                        },
                        child: const Text('Lihat Detail'),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
