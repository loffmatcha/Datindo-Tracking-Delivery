import 'dart:async';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:dispatch_tracking/core/utils/sync_log.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:dispatch_tracking/features/auth/presentation/auth_provider.dart';
import 'package:dispatch_tracking/features/tasks/presentation/task_provider.dart';
import 'package:dispatch_tracking/features/history/presentation/history_provider.dart';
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
import 'package:dispatch_tracking/features/vehicles/presentation/vehicle_plate_list_screen.dart';

/// Admin dashboard — main screen after login.
class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({super.key});

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen>
    with WidgetsBindingObserver {
  int _currentIndex = 0;
  late final TaskProvider _taskProvider;
  late final DriverProvider _driverProvider;
  late final HistoryProvider _historyProvider;
  StreamSubscription<RemoteMessage>? _pushSub;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    // Back in the foreground: re-attach realtime and refresh immediately.
    unawaited(_taskProvider.refreshActive());
    unawaited(_driverProvider.listenToDrivers(silent: true));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pushSub?.cancel();
    _taskProvider.reset(notify: false);
    _driverProvider.reset(notify: false);
    _historyProvider.reset(notify: false);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final taskProvider = context.read<TaskProvider>();
    final driverProvider = context.read<DriverProvider>();
    _taskProvider = taskProvider;
    _driverProvider = driverProvider;
    _historyProvider = context.read<HistoryProvider>();
    // Ada push masuk (tugas ditolak/diubah driver) -> segarkan seketika.
    _pushSub = context.read<AuthProvider>().foregroundPush.listen((m) {
      if (!mounted) return;
      syncLog('push', '${m.data['type']} ${m.data['taskId']}');
      unawaited(_taskProvider.refreshActive());
      unawaited(_driverProvider.refreshNow());
    });
    taskProvider.listenToAllTasks();
    taskProvider.listenToRejectedTasks();
    driverProvider.listenToDrivers();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _currentIndex,
        children: [
          _AdminHomeTab(onOpenTab: (i) => setState(() => _currentIndex = i)),
          AdminTaskListScreen(),
          DriverListScreen(),
          AdminTrackingScreen(),
          _AdminMoreTab(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentIndex,
        onDestinationSelected: (index) {
          setState(() => _currentIndex = index);
          if (index == 2) context.read<DriverProvider>().refreshNow();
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
            label: 'Peta',
          ),
          NavigationDestination(
            icon: Icon(Icons.more_horiz),
            selectedIcon: Icon(Icons.more_horiz),
            label: 'Lainnya',
          ),
        ],
      ),
    );
  }
}

/// Admin home tab with summary and alerts.
class _AdminHomeTab extends StatelessWidget {
  final void Function(int tabIndex) onOpenTab;
  const _AdminHomeTab({required this.onOpenTab});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Dashboard Admin'),
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          final tasks = context.read<TaskProvider>();
          final drivers = context.read<DriverProvider>();
          await tasks.refreshActive();
          await drivers.listenToDrivers(silent: true);
          HapticFeedback.selectionClick();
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
                      IntrinsicHeight(
                        child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: _SummaryCard(
                              title: 'Menunggu',
                              onTap: () {
                                AdminTaskListScreen.requestedFilter.value =
                                    'PENDING';
                                onOpenTab(1);
                              },
                              count: pending,
                              color: AppTheme.pendingColor,
                              icon: Icons.hourglass_empty,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _SummaryCard(
                              title: 'Aktif',
                              onTap: () {
                                AdminTaskListScreen.requestedFilter.value =
                                    'ACTIVE';
                                onOpenTab(1);
                              },
                              count: active,
                              color: AppTheme.acceptedColor,
                              icon: Icons.directions_car,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _SummaryCard(
                              title: 'Selesai',
                              onTap: () {
                                AdminTaskListScreen.requestedFilter.value =
                                    'COMPLETED';
                                onOpenTab(1);
                              },
                              count: completed,
                              color: AppTheme.completedColor,
                              icon: Icons.check_circle,
                            ),
                          ),
                        ],
                      ),
                      ),
                      const SizedBox(height: 16),

                      // Rejected tasks alert
                      Consumer<TaskProvider>(
                        builder: (context, tp, _) {
                          if (tp.rejectedTasks.isEmpty) {
                            return const SizedBox.shrink();
                          }
                          return Card(
                            color: AppTheme.warningSoft,
                            elevation: 2,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                              side: const BorderSide(
                                color: AppTheme.warningColor,
                                width: 1.5,
                              ),
                            ),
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
                                        'Perlu Driver Baru (${tp.rejectedTasks.length})',
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleSmall
                                            ?.copyWith(
                                              fontWeight: FontWeight.bold,
                                              color: AppTheme.warningFg,
                                            ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Driver menolak tugas ini. Ketuk untuk memilih driver pengganti.',
                                    style: TextStyle(fontSize: 14, color: AppTheme.warningFg),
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
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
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
                                  if (tp.rejectedTasks.length > 3)
                                    ListTile(
                                      dense: true,
                                      contentPadding: EdgeInsets.zero,
                                      title: Text(
                                        'Lihat semua (${tp.rejectedTasks.length})',
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                          color: AppTheme.warningFg,
                                        ),
                                      ),
                                      trailing: Icon(
                                        Icons.chevron_right,
                                        color: AppTheme.warningFg,
                                      ),
                                      onTap: () {
                                        AdminTaskListScreen.requestedFilter
                                            .value = 'REJECTED';
                                        onOpenTab(1);
                                      },
                                    ),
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
                      onTap: () => onOpenTab(2),
                      trailing: const Icon(Icons.chevron_right),
                      leading: CircleAvatar(
                        backgroundColor: onlineCount > 0
                            ? AppTheme.successColor
                            : Colors.grey,
                        child: const Icon(Icons.people, color: Colors.white),
                      ),
                      title: Text('Driver siap menerima tugas: $onlineCount'),
                      subtitle: Text(
                        'Dari ${driverProvider.drivers.length} driver terdaftar',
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
        label: const Text('Tugas Baru'),
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  final String title;
  final int count;
  final Color color;
  final IconData icon;
  final VoidCallback? onTap;

  const _SummaryCard({
    this.onTap,
    required this.title,
    required this.count,
    required this.color,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    // Everything inside is scaled down (never wrapped or clipped) on narrow
    // phones or with a large system font, so the three cards always line up.
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                onTap!();
              },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: color, size: 28),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '$count',
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: color,
                  ),
                ),
              ),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  title,
                  maxLines: 1,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Lihat',
                      style: TextStyle(fontSize: AppTheme.typeMeta, color: AppTheme.textMuted),
                    ),
                    Icon(Icons.chevron_right, size: 16, color: AppTheme.textMuted),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}


/// "Lainnya" tab: profile, activity history, sign out.
class _AdminMoreTab extends StatelessWidget {
  const _AdminMoreTab();

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().currentUser;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Lainnya'),
        automaticallyImplyLeading: false,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: AppTheme.primaryColor,
                child: const Icon(Icons.person, color: Colors.white),
              ),
              title: Text(user?.name ?? 'Admin',
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text(user?.email ?? ''),
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.confirmation_number_outlined),
              title: const Text('Master Plat Nomor'),
              subtitle: const Text('Kelola daftar plat kendaraan'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const VehiclePlateListScreen(),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.history),
              title: const Text('Riwayat Aktivitas'),
              subtitle: const Text('Semua kejadian pada tugas, urut waktu'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const HistoryScreen(isAdmin: true),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 24),
          OutlinedButton.icon(
            icon: const Icon(Icons.logout),
            label: const Text('Keluar dari Akun'),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTheme.dangerFg,
              minimumSize: const Size.fromHeight(52),
            ),
            onPressed: () async {
              final confirmed = await showConfirmDialog(
                context,
                title: 'Keluar dari akun?',
                message: 'Anda perlu masuk lagi untuk memakai aplikasi.',
                confirmText: 'Keluar',
                isDanger: true,
              );
              if (confirmed && context.mounted) {
                context.read<AuthProvider>().signOut();
              }
            },
          ),
        ],
      ),
    );
  }
}
