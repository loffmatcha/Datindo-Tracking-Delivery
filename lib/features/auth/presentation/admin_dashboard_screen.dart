import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:dispatch_tracking/features/auth/presentation/auth_provider.dart';
import 'package:dispatch_tracking/features/tasks/presentation/task_provider.dart';
import 'package:dispatch_tracking/features/drivers/presentation/driver_provider.dart';
import 'package:dispatch_tracking/app/theme/app_theme.dart';
import 'package:dispatch_tracking/core/utils/vehicle_icons.dart';
import 'package:dispatch_tracking/core/utils/widgets.dart';

import 'package:dispatch_tracking/features/tasks/presentation/admin_task_list_screen.dart';
import 'package:dispatch_tracking/features/drivers/presentation/driver_list_screen.dart';
import 'package:dispatch_tracking/features/tasks/presentation/create_task_screen.dart';
import 'package:dispatch_tracking/features/tasks/presentation/task_detail_screen.dart';
import 'package:dispatch_tracking/features/history/presentation/history_screen.dart';
import 'package:dispatch_tracking/features/tracking/presentation/admin_tracking_screen.dart';

/// Admin dashboard — main screen after login.
class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({super.key});

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  int _currentIndex = 0;

  @override
  void initState() {
    super.initState();
    final taskProvider = context.read<TaskProvider>();
    final driverProvider = context.read<DriverProvider>();
    taskProvider.listenToAllTasks();
    taskProvider.listenToRejectedTasks();
    driverProvider.listenToDrivers();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _currentIndex,
        children: const [
          _AdminHomeTab(),
          AdminTaskListScreen(),
          DriverListScreen(),
          AdminTrackingScreen(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentIndex,
        onDestinationSelected: (index) {
          setState(() => _currentIndex = index);
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.dashboard_outlined),
            selectedIcon: Icon(Icons.dashboard),
            label: 'Dashboard',
          ),
          NavigationDestination(
            icon: Icon(Icons.assignment_outlined),
            selectedIcon: Icon(Icons.assignment),
            label: 'Tugas',
          ),
          NavigationDestination(
            icon: Icon(Icons.people_outlined),
            selectedIcon: Icon(Icons.people),
            label: 'Driver',
          ),
          NavigationDestination(
            icon: Icon(Icons.map_outlined),
            selectedIcon: Icon(Icons.map),
            label: 'Tracking',
          ),
        ],
      ),
    );
  }
}

/// Admin home tab with summary and alerts.
class _AdminHomeTab extends StatelessWidget {
  const _AdminHomeTab();

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Dashboard Admin'),
        actions: [
          IconButton(
            icon: const Icon(Icons.history),
            tooltip: 'Riwayat',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const HistoryScreen(isAdmin: true),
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
                context.read<AuthProvider>().signOut();
              }
            },
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          context.read<TaskProvider>().listenToAllTasks();
          context.read<DriverProvider>().listenToDrivers();
        },
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Welcome card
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
                              'Selamat datang,',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            Text(
                              auth.currentUser?.name ?? 'Admin',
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

              // Summary cards
              Consumer<TaskProvider>(
                builder: (context, taskProvider, _) {
                  final tasks = taskProvider.tasks;
                  final pending = tasks.where((t) => t.isPending).length;
                  final active = tasks.where((t) => t.isActive).length;
                  final completed = tasks.where((t) => t.isCompleted).length;

                  return Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: _SummaryCard(
                              title: 'Menunggu',
                              count: pending,
                              color: AppTheme.pendingColor,
                              icon: Icons.hourglass_empty,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: _SummaryCard(
                              title: 'Aktif',
                              count: active,
                              color: AppTheme.acceptedColor,
                              icon: Icons.directions_car,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: _SummaryCard(
                              title: 'Selesai',
                              count: completed,
                              color: AppTheme.completedColor,
                              icon: Icons.check_circle,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),

                      // Rejected tasks alert
                      Consumer<TaskProvider>(
                        builder: (context, tp, _) {
                          if (tp.rejectedTasks.isEmpty) {
                            return const SizedBox.shrink();
                          }
                          return Card(
                            color: Colors.orange.shade50,
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Icon(
                                        Icons.warning_amber,
                                        color: AppTheme.warningColor,
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        'Tugas Ditolak (${tp.rejectedTasks.length})',
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleSmall
                                            ?.copyWith(
                                              fontWeight: FontWeight.bold,
                                              color: AppTheme.warningColor,
                                            ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  ...tp.rejectedTasks.take(3).map((task) {
                                    final dimensions = task.formattedDimensions;
                                    final details = <String>[
                                      task.displayTaskType,
                                      if (task.itemSize.isNotEmpty)
                                        task.itemSize,
                                      task.displayLicensePlate,
                                      if (dimensions != null) dimensions,
                                      if ((task.rejectionReason ?? '')
                                          .isNotEmpty)
                                        task.rejectionReason!,
                                    ].join(' \u2022 ');

                                    return ListTile(
                                      dense: true,
                                      contentPadding: EdgeInsets.zero,
                                      leading: Icon(
                                        vehicleIconFor(task.vehicleRequired),
                                        size: 20,
                                      ),
                                      title: Text(
                                        '${task.displayTitle} - ${task.pickupLocation}',
                                        style: const TextStyle(fontSize: 14),
                                      ),
                                      subtitle: Text(
                                        details,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      trailing: const Icon(
                                        Icons.arrow_forward_ios,
                                        size: 16,
                                      ),
                                      onTap: () {
                                        Navigator.of(context).push(
                                          MaterialPageRoute(
                                            builder: (_) => TaskDetailScreen(
                                              taskId: task.taskId,
                                              isAdmin: true,
                                            ),
                                          ),
                                        );
                                      },
                                    );
                                  }),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  );
                },
              ),

              const SizedBox(height: 16),

              // Driver summary
              Consumer<DriverProvider>(
                builder: (context, driverProvider, _) {
                  final onlineCount = driverProvider.drivers
                      .where((d) => d.isOnline)
                      .length;
                  return Card(
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: onlineCount > 0
                            ? AppTheme.successColor
                            : Colors.grey,
                        child: const Icon(Icons.people, color: Colors.white),
                      ),
                      title: Text('Driver Online: $onlineCount'),
                      subtitle: Text(
                        'Total: ${driverProvider.drivers.length} driver',
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () {
          Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const CreateTaskScreen()));
        },
        icon: const Icon(Icons.add),
        label: const Text('Buat Tugas'),
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  final String title;
  final int count;
  final Color color;
  final IconData icon;

  const _SummaryCard({
    required this.title,
    required this.count,
    required this.color,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Icon(icon, color: color, size: 28),
            const SizedBox(height: 8),
            Text(
              '$count',
              style: Theme.of(context).textTheme.headlineSmall
                  ?.copyWith(fontWeight: FontWeight.bold, color: color),
            ),
            Text(title, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}
