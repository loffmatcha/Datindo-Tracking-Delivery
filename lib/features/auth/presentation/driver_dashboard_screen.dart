import 'dart:async';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:dispatch_tracking/features/evidence/presentation/evidence_queue_controller.dart';
import 'package:dispatch_tracking/core/utils/sync_log.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:dispatch_tracking/features/auth/presentation/auth_provider.dart';
import 'package:dispatch_tracking/features/tasks/presentation/task_provider.dart';
import 'package:dispatch_tracking/features/drivers/presentation/driver_provider.dart';
import 'package:dispatch_tracking/features/tracking/presentation/tracking_provider.dart';
import 'package:dispatch_tracking/features/tasks/domain/task_model.dart';
import 'package:dispatch_tracking/features/tasks/presentation/task_detail_screen.dart';
import 'package:dispatch_tracking/features/history/presentation/history_screen.dart';
import 'package:dispatch_tracking/features/history/presentation/history_provider.dart';
import 'package:dispatch_tracking/core/utils/vehicle_icons.dart';
import 'package:dispatch_tracking/core/utils/widgets.dart';
import 'package:dispatch_tracking/core/constants/enums.dart';
import 'package:dispatch_tracking/core/services/location_tracking_state.dart';
import 'package:dispatch_tracking/app/theme/app_theme.dart';
import 'package:dispatch_tracking/core/utils/app_time.dart';

/// Driver dashboard screen.
class DriverDashboardScreen extends StatefulWidget {
  const DriverDashboardScreen({super.key});

  @override
  State<DriverDashboardScreen> createState() => _DriverDashboardScreenState();
}

class _DriverDashboardScreenState extends State<DriverDashboardScreen>
    with WidgetsBindingObserver {
  int _tab = 0;

  late final TaskProvider _taskProvider;
  late final DriverProvider _driverProvider;
  late final HistoryProvider _historyProvider;
  StreamSubscription<Task>? _committedSub;
  StreamSubscription<RemoteMessage>? _pushSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final auth = context.read<AuthProvider>();
    final taskProvider = context.read<TaskProvider>();
    final driverProvider = context.read<DriverProvider>();
    _taskProvider = taskProvider;
    _driverProvider = driverProvider;
    _historyProvider = context.read<HistoryProvider>();

    // Foto selesai terkirim -> status tugas langsung berubah di semua layar.
    _committedSub = context
        .read<EvidenceQueueController>()
        .committedTasks
        .listen((task) {
          if (!mounted) return;
          taskProvider.applyCommitted(task);
          _historyProvider.refresh();
        });

    // Push "Tugas Baru"/perubahan dari admin -> daftar tugas langsung segar.
    _pushSub = auth.foregroundPush.listen((m) {
      if (!mounted) return;
      syncLog('push', '${m.data['type']} ${m.data['taskId']}');
      unawaited(taskProvider.refreshActive());
    });

    // Defer listener startup until after the first frame: listenToDriverTasks
    // synchronously notifies (loading state), and notifying during initState's
    // build phase throws markNeedsBuild-during-build and can disturb rebuilds.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(taskProvider.listenToDriverTasks(auth.userId));
      unawaited(driverProvider.listenToDrivers());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    // Back in the foreground: the realtime connection may have been dropped
    // while the app was in the background, so refresh data right away.
    unawaited(_taskProvider.refreshActive());
    unawaited(_driverProvider.loadDrivers(silent: true));
    final auth = context.read<AuthProvider>();
    unawaited(
      context.read<TrackingProvider>().resumeTrackingForUser(auth.currentUser),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // Leaving the driver area (sign-out): stop listeners and drop this
    // account's data so the next login starts clean.
    _taskProvider.reset(notify: false);
    _driverProvider.reset(notify: false);
    _historyProvider.reset(notify: false);
    _committedSub?.cancel();
    _pushSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _tab,
        children: [
          _buildTasksTab(context),
          // Rebuilt on every visit so the history listener is re-attached
          // (task detail screens reuse the same HistoryProvider).
          _tab == 1
              ? const HistoryScreen(isAdmin: false, embedded: true)
              : const SizedBox.shrink(),
          const _DriverAccountTab(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        height: MediaQuery.of(context).orientation == Orientation.landscape
            ? 56
            : null,
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.assignment_outlined),
            selectedIcon: Icon(Icons.assignment),
            label: 'Tugas',
          ),
          NavigationDestination(
            icon: Icon(Icons.history),
            selectedIcon: Icon(Icons.history),
            label: 'Riwayat',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person),
            label: 'Akun',
          ),
        ],
      ),
    );
  }

  Widget _buildTasksTab(BuildContext context) {
    final auth = context.watch<AuthProvider>();

    return Scaffold(
      appBar: AppBar(
        title: Consumer<TaskProvider>(
          builder: (context, tp, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Tugas Saya'),
              Text(
                syncLabel(tp.lastSyncAt),
                style: TextStyle(fontSize: AppTheme.typeMeta, color: AppTheme.ink.withValues(alpha: 0.75)),
              ),
            ],
          ),
        ),
      ),
      body: Column(
        children: [
          const _DriverTrackingBanner(),
          Expanded(
            child: Consumer<TaskProvider>(
              builder: (context, taskProvider, _) {
                if (taskProvider.isLoading) {
                  return const LoadingWidget(message: 'Memuat tugas...');
                }

                if (taskProvider.error != null) {
                  return ErrorStateWidget(
                    message: taskProvider.error!,
                    onRetry: () =>
                        taskProvider.listenToDriverTasks(auth.userId),
                  );
                }

                // Separate tasks by status. Only tasks still assigned to this
                // driver are shown: a rejected task is unassigned by the
                // server and must not keep stale Terima/Tolak buttons.
                final myTasks = taskProvider.tasks
                    .where((t) => t.assignedDriverId == auth.userId)
                    .toList();
                final nextTask = myTasks
                        .where((t) => t.isActive)
                        .firstOrNull ??
                    myTasks
                        .where((t) => t.status == TaskStatus.PENDING)
                        .firstOrNull;
                final pendingTasks = myTasks
                    .where((t) =>
                        t.status == TaskStatus.PENDING &&
                        t.taskId != nextTask?.taskId)
                    .toList();
                final activeTasks = myTasks
                    .where((t) => t.isActive && t.taskId != nextTask?.taskId)
                    .toList();
                final completedTasks = myTasks
                    .where((t) => t.status == TaskStatus.COMPLETED)
                    .toList();

                if (myTasks.isEmpty) {
                  return const EmptyStateWidget(
                    icon: Icons.assignment_outlined,
                    title: 'Belum ada tugas',
                    subtitle:
                        'Tugas yang ditugaskan kepada Anda akan muncul di sini',
                  );
                }

                return RefreshIndicator(
                  onRefresh: () async {
                    await taskProvider.listenToDriverTasks(
                      auth.userId,
                      silent: true,
                    );
                    HapticFeedback.selectionClick();
                  },
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      if (nextTask != null) ...[
                        AnimatedSwitcher(
                          duration: AppTheme.motionNormal,
                          switchInCurve: Curves.easeOut,
                          switchOutCurve: Curves.easeIn,
                          child: _NextTaskCard(
                            key: ValueKey<String>(
                              '${nextTask.taskId}:${nextTask.status.name}',
                            ),
                            task: nextTask,
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],

                      // Welcome (secondary: after the main task card)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            children: [
                              CircleAvatar(
                                radius: 18,
                                backgroundColor: AppTheme.primaryColor,
                                child: const Icon(
                                  Icons.person,
                                  color: Colors.white,
                                  size: 20,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  'Halo, ${auth.currentUser?.name ?? 'Driver'}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleSmall,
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
                          title: 'Perlu Dijawab: Terima atau Tolak',
                          count: pendingTasks.length,
                          color: AppTheme.pendingColor,
                        ),
                        ...pendingTasks.map(
                          (task) => _DriverTaskCard(task: task),
                        ),
                        const SizedBox(height: 16),
                      ],

                      // Active tasks
                      if (activeTasks.isNotEmpty) ...[
                        _SectionHeader(
                          title: 'Tugas Aktif',
                          count: activeTasks.length,
                          color: AppTheme.acceptedColor,
                        ),
                        ...activeTasks.map(
                          (task) => _DriverTaskCard(task: task),
                        ),
                        const SizedBox(height: 16),
                      ],

                      // Completed tasks (latest 5)
                      if (completedTasks.isNotEmpty) ...[
                        _SectionHeader(
                          title: 'Selesai (5 terbaru)',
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
          ),
        ],
      ),
    );
  }
}

class _DriverTrackingBanner extends StatelessWidget {
  const _DriverTrackingBanner();

  @override
  Widget build(BuildContext context) {
    final tracking = context.watch<TrackingProvider>();
    final auth = context.watch<AuthProvider>();
    final state = tracking.locationState;

    // Normal operation needs no banner. Only problems the driver must fix
    // (GPS off, permission missing) are shown.
    if (state == LocationTrackingState.tracking ||
        state == LocationTrackingState.stopped) {
      return const SizedBox.shrink();
    }

    final IconData icon;
    final Color background;
    final Color foreground;
    final String title;
    String? message;
    String? actionLabel;
    Future<void> Function()? action;

    switch (state) {
      case LocationTrackingState.tracking:
        icon = Icons.location_on;
        background = AppTheme.successSoft;
        foreground = AppTheme.successFg;
        title = 'Lokasi Anda sedang dibagikan ke Admin';
        message = 'Berjalan selama Anda masuk ke aplikasi.';
      case LocationTrackingState.requestingPermission:
        icon = Icons.location_searching;
        background = AppTheme.infoSoft;
        foreground = AppTheme.infoFg;
        title = 'Meminta izin lokasi...';
      case LocationTrackingState.starting:
        icon = Icons.gps_fixed;
        background = AppTheme.infoSoft;
        foreground = AppTheme.infoFg;
        title = 'Menyiapkan berbagi lokasi...';
      case LocationTrackingState.permissionDenied:
        icon = Icons.location_off;
        background = AppTheme.warningSoft;
        foreground = AppTheme.warningFg;
        title = 'Izin lokasi belum diberikan';
        message = 'Admin tidak dapat melihat posisi Anda.';
        actionLabel = 'Izinkan';
        action = () async {
          await tracking.retryTracking(auth.userId);
        };
      case LocationTrackingState.permissionDeniedForever:
        icon = Icons.location_disabled;
        background = AppTheme.dangerSoft;
        foreground = AppTheme.dangerFg;
        title = 'Izin lokasi diblokir';
        message = 'Aktifkan izin lokasi dari pengaturan aplikasi.';
        actionLabel = 'Buka Pengaturan';
        action = () async {
          await tracking.openAppSettings();
        };
      case LocationTrackingState.locationDisabled:
        icon = Icons.location_off;
        background = AppTheme.warningSoft;
        foreground = AppTheme.warningFg;
        title = 'GPS di HP Anda mati';
        message = 'Aktifkan GPS agar Admin dapat melihat posisi Anda.';
        actionLabel = 'Aktifkan';
        action = () async {
          await tracking.openLocationSettings();
        };
      case LocationTrackingState.serviceError:
        icon = Icons.gps_off;
        background = AppTheme.warningSoft;
        foreground = AppTheme.warningFg;
        title = 'GPS belum bisa dipakai';
        message = tracking.locationError;
        actionLabel = 'Coba Lagi';
        action = () async {
          await tracking.retryTracking(auth.userId);
        };
      case LocationTrackingState.stopping:
        icon = Icons.hourglass_bottom;
        background = Colors.grey.shade200;
        foreground = AppTheme.textMuted;
        title = 'Menghentikan berbagi lokasi...';
      case LocationTrackingState.stopped:
        icon = Icons.location_off;
        background = AppTheme.warningSoft;
        foreground = AppTheme.warningFg;
        title = 'Lokasi Anda belum dibagikan';
        message = 'Admin tidak dapat melihat posisi Anda.';
        actionLabel = 'Nyalakan';
        action = () async {
          await tracking.retryTracking(auth.userId);
        };
    }

    return Material(
      color: background,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          children: [
            Icon(icon, size: 20, color: foreground),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: foreground,
                    ),
                  ),
                  if (message != null)
                    Text(
                      message,
                      style: TextStyle(
                        fontSize: 14,
                        color: foreground,
                      ),
                    ),
                ],
              ),
            ),
            if (action != null)
              TextButton(
                onPressed: () => unawaited(action!()),
                style: TextButton.styleFrom(foregroundColor: foreground),
                child: Text(actionLabel!),
              ),
          ],
        ),
      ),
    );
  }
}

/// Big "what should I do now" card shown at the top of the driver home.
class _NextTaskCard extends StatelessWidget {
  final Task task;
  const _NextTaskCard({super.key, required this.task});

  String get _buttonLabel {
    switch (task.status) {
      case TaskStatus.PENDING:
        return 'Buka & Jawab Tugas';
      case TaskStatus.ACCEPTED:
        return 'Mulai Jalan';
      case TaskStatus.ON_THE_WAY:
        return 'Sudah Ambil Barang (Foto)';
      case TaskStatus.PICKED_UP:
        return 'Selesai & Serahkan (Foto)';
      case TaskStatus.COMPLETED:
        return 'Lihat Tugas';
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = AppTheme.statusColor(task.status.name);
    return Card(
      elevation: 3,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: color, width: 2.5),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(
                  task.status == TaskStatus.PENDING
                      ? 'TUGAS BARU UNTUK ANDA'
                      : 'TUGAS SEKARANG',
                  style: TextStyle(
                    fontSize: AppTheme.typeMeta,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.5,
                    color: AppTheme.textMuted,
                  ),
                ),
                const Spacer(),
                StatusBadge(
                  label: task.status.displayName,
                  color: color,
                  icon: AppTheme.statusIcon(task.status.name),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(vehicleIconFor(task.vehicleRequired), size: 26),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    task.displayTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _AddressLine(
              icon: Icons.storefront,
              label: 'Ambil di',
              value: task.pickupLocation,
            ),
            const SizedBox(height: 4),
            _AddressLine(
              icon: Icons.flag,
              label: 'Antar ke',
              value: task.destinationLocation,
            ),
            const SizedBox(height: 16),
            if (task.status == TaskStatus.PENDING)
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        rejectTaskFlow(context, task);
                      },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.errorText,
                        side: const BorderSide(
                          color: AppTheme.errorText,
                          width: 1.5,
                        ),
                      ),
                      child: const Text('Tolak'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: ElevatedButton(
                      onPressed: () {
                        HapticFeedback.lightImpact();
                        acceptTaskFlow(context, task);
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryColor,
                        foregroundColor: Colors.white,
                      ),
                      child: const Text('Terima'),
                    ),
                  ),
                ],
              )
            else
              ElevatedButton(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          TaskDetailScreen(taskId: task.taskId, isAdmin: false),
                    ),
                  );
                },
                child: Text(_buttonLabel),
              ),
            if (task.status == TaskStatus.PENDING)
              TextButton(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          TaskDetailScreen(taskId: task.taskId, isAdmin: false),
                    ),
                  );
                },
                child: const Text('Lihat detail tugas'),
              ),
          ],
        ),
      ),
    );
  }
}

class _AddressLine extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  const _AddressLine({
    required this.icon,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: AppTheme.textMuted),
        const SizedBox(width: 8),
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '$label: ',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                TextSpan(text: value),
              ],
            ),
            style: const TextStyle(fontSize: AppTheme.typeBodyLg, height: 1.3),
          ),
        ),
      ],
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
                fontSize: 14,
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
                  Icon(Icons.location_on, size: 16, color: AppTheme.textMuted),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      '${task.pickupLocation} → ${task.destinationLocation}',
                      style: Theme.of(context).textTheme.bodyMedium,
                      maxLines: 3,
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
                    color: AppTheme.textMuted,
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
                    Icon(Icons.straighten, size: 16, color: AppTheme.textMuted),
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
                  Icon(Icons.access_time, size: 16, color: AppTheme.textMuted),
                  const SizedBox(width: 4),
                  Text(
                    AppTime.format(task.createdAt, 'dd MMM yyyy, HH:mm'),
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: AppTheme.textMuted),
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
                        onPressed: () => rejectTaskFlow(context, task),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.dangerFg,
                          minimumSize: const Size.fromHeight(48),
                        ),
                        child: const Text('Tolak'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: () {
                          HapticFeedback.lightImpact();
                          acceptTaskFlow(context, task);
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.primaryColor,
                          foregroundColor: Colors.white,
                          minimumSize: const Size.fromHeight(48),
                        ),
                        child: const Text('Terima'),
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


/// Account tab: profile, availability, location status, sign out.
class _DriverAccountTab extends StatelessWidget {
  const _DriverAccountTab();

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final user = auth.currentUser;

    return Scaffold(
      appBar: AppBar(title: const Text('Akun Saya')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 28,
                    backgroundColor: AppTheme.primaryColor,
                    child: const Icon(Icons.person, color: Colors.white, size: 30),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          user?.name ?? 'Driver',
                          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                        ),
                        if ((user?.email ?? '').isNotEmpty)
                          Text(user!.email, style: const TextStyle(fontSize: 14)),
                        if ((user?.phone ?? '').isNotEmpty)
                          Text(user!.phone, style: const TextStyle(fontSize: 14)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Consumer<DriverProvider>(
            builder: (context, dp, _) {
              final me = dp.drivers.where((d) => d.id == auth.userId).firstOrNull;
              final isOnline = me?.isOnline ?? false;
              return Card(
                child: SwitchListTile(
                  title: const Text(
                    'Siap menerima tugas',
                    style: TextStyle(fontSize: AppTheme.typeBodyLg, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    isOnline
                        ? 'Admin melihat Anda siap dan bisa memberi tugas baru.'
                        : 'Nyalakan jika Anda siap menerima tugas baru.',
                    style: const TextStyle(fontSize: 14),
                  ),
                  value: isOnline,
                  onChanged: (v) async {
                    final ok = await dp.updateOnlineStatus(auth.userId, v);
                    if (!ok && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Status belum tersimpan. Periksa sinyal Anda lalu coba lagi.',
                          ),
                          backgroundColor: AppTheme.errorColor,
                        ),
                      );
                    }
                  },
                ),
              );
            },
          ),
          const SizedBox(height: 12),
          const _DriverTrackingBanner(),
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
                message: 'Anda akan keluar dari akun ini.',
                confirmText: 'Keluar',
                isDanger: true,
              );
              if (confirmed && context.mounted) {
                final tracking = context.read<TrackingProvider>();
                final authProvider = context.read<AuthProvider>();
                await tracking.stopTracking();
                await authProvider.signOut();
              }
            },
          ),
        ],
      ),
    );
  }
}
