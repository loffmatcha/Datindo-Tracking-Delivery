import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:dispatch_tracking/app/theme/app_theme.dart';
import 'package:dispatch_tracking/core/services/background_keeper.dart';
import 'package:dispatch_tracking/features/auth/domain/user_model.dart';
import 'package:dispatch_tracking/features/auth/presentation/driver_dashboard_screen.dart';
import 'package:dispatch_tracking/features/permissions/permission_service.dart';
import 'package:dispatch_tracking/features/tracking/presentation/tracking_provider.dart';

/// Mandatory driver setup shown after login.
///
/// Location, notifications, and battery-optimization exemption are required
/// so the driver stays visible to admin even after the app is swiped from
/// recent apps. There is deliberately no skip button.
class DriverAccessGate extends StatefulWidget {
  const DriverAccessGate({super.key, required this.user});

  final AppUser user;

  @override
  State<DriverAccessGate> createState() => _DriverAccessGateState();
}

class _DriverAccessGateState extends State<DriverAccessGate>
    with WidgetsBindingObserver {
  AppPermissionSnapshot? _permissions;
  bool _batteryIgnored = false;
  bool _busy = false;
  String? _busyLabel;
  bool _trackingStarted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refresh());
    }
  }

  bool get _isReady {
    final permissions = _permissions;
    if (permissions == null) return false;
    final locationOk =
        permissions.location == AppPermissionState.unavailable ||
        (permissions.location == AppPermissionState.granted &&
            permissions.locationServiceEnabled);
    final notificationOk =
        permissions.notification == AppPermissionState.granted ||
        permissions.notification == AppPermissionState.unavailable;
    return locationOk && notificationOk && _batteryIgnored;
  }

  Future<void> _refresh() async {
    final permissions = await PermissionService.checkAll();
    final batteryIgnored = await BackgroundKeeper.isBatteryOptimizationIgnored();
    if (!mounted) return;
    setState(() {
      _permissions = permissions;
      _batteryIgnored = batteryIgnored;
    });
    if (_isReady && !_trackingStarted) {
      _trackingStarted = true;
      unawaited(
        context.read<TrackingProvider>().reconcileTrackingForUser(
          widget.user,
        ),
      );
    }
  }

  Future<void> _run(String label, Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _busyLabel = label;
    });
    try {
      await action();
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyLabel = null;
        });
      }
      await _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isReady) {
      return const DriverDashboardScreen();
    }
    final permissions = _permissions;
    return Scaffold(
      backgroundColor: AppTheme.background,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Icon(
                          Icons.location_on_rounded,
                          size: 56,
                          color: AppTheme.primaryColor,
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Aktifkan Layanan Aplikasi',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                            color: AppTheme.ink,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Agar penugasan dapat diarahkan ke lokasi terdekat '
                          'dan koordinasi kerja berjalan lancar.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: AppTheme.typeBody,
                            height: 1.35,
                            color: AppTheme.ink.withValues(alpha: 0.8),
                          ),
                        ),
                        const SizedBox(height: 16),
                        const _EducationCard(),
                        const SizedBox(height: 12),
                        if (permissions == null)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 24),
                            child: Center(child: CircularProgressIndicator()),
                          )
                        else ...[
                          _RequiredCard(
                            icon: Icons.location_on_outlined,
                            title: 'Lokasi (Wajib)',
                            description:
                                'Pilih "Saat aplikasi digunakan" dan lokasi '
                                'Tepat.',
                            state: permissions.location,
                            actionLabel:
                                permissions.location ==
                                    AppPermissionState.permanentlyDenied
                                ? 'Buka Pengaturan'
                                : 'Aktifkan',
                            busy: _busy,
                            onPressed: () => _run('Meminta izin lokasi...', () async {
                              if (permissions.location ==
                                  AppPermissionState.permanentlyDenied) {
                                await PermissionService.openAppSettings();
                              } else {
                                await PermissionService.requestLocation();
                              }
                            }),
                            extra:
                                permissions.location ==
                                        AppPermissionState.granted &&
                                    !permissions.locationServiceEnabled
                                ? _GpsOffRow(
                                    onEnable: () => _run(
                                      'Membuka pengaturan lokasi...',
                                      () async {
                                        await PermissionService
                                            .openLocationSettings();
                                      },
                                    ),
                                  )
                                : null,
                          ),
                          const SizedBox(height: 8),
                          _RequiredCard(
                            icon: Icons.notifications_active_outlined,
                            title: 'Notifikasi (Wajib)',
                            description:
                                'Agar aplikasi tetap berjalan saat dibutuhkan.',
                            state: permissions.notification,
                            actionLabel:
                                permissions.notification ==
                                    AppPermissionState.permanentlyDenied
                                ? 'Buka Pengaturan'
                                : 'Aktifkan',
                            busy: _busy,
                            onPressed: () => _run('Meminta izin notifikasi...', () async {
                              if (permissions.notification ==
                                  AppPermissionState.permanentlyDenied) {
                                await PermissionService.openAppSettings();
                              } else {
                                await PermissionService.requestNotifications();
                              }
                            }),
                          ),
                          const SizedBox(height: 8),
                          _RequiredCard(
                            icon: Icons.battery_charging_full_outlined,
                            title: 'Baterai (Wajib)',
                            description:
                                'Pilih "Tidak dibatasi" agar aplikasi tidak '
                                'berhenti saat layar dikunci atau berpindah '
                                'aplikasi.',
                            state: _batteryIgnored
                                ? AppPermissionState.granted
                                : AppPermissionState.denied,
                            actionLabel: _batteryIgnored
                                ? 'Sudah Aktif'
                                : 'Buka Pengaturan',
                            busy: _busy,
                            onPressed: _batteryIgnored
                                ? null
                                : () => _run(
                                    'Membuka pengaturan baterai...',
                                    BackgroundKeeper
                                        .requestBatteryOptimizationExemption,
                                  ),
                          ),
                          const SizedBox(height: 8),
                          _AutostartCard(
                            busy: _busy,
                            onPressed: () => _run(
                              'Membuka pengaturan aplikasi...',
                              () async {
                                await PermissionService.openAppSettings();
                              },
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (_busy)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _busyLabel ?? 'Memproses...',
                      style: const TextStyle(color: AppTheme.textMuted),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _EducationCard extends StatelessWidget {
  const _EducationCard();

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      color: AppTheme.primarySoft,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: const [
            Text(
              'Perlu diketahui',
              style: TextStyle(
                fontSize: AppTheme.typeBody,
                fontWeight: FontWeight.bold,
                color: AppTheme.ink,
              ),
            ),
            SizedBox(height: 4),
            _Bullet(
              'Aplikasi tetap berjalan meskipun ditutup dari daftar '
              'aplikasi.',
            ),
            _Bullet(
              'Layanan berhenti saat Anda keluar dari akun atau memilih '
              'Paksa Berhenti.',
            ),
          ],
        ),
      ),
    );
  }
}

class _Bullet extends StatelessWidget {
  const _Bullet(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('• ', style: TextStyle(fontSize: 14)),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: 14, height: 1.3),
            ),
          ),
        ],
      ),
    );
  }
}

class _RequiredCard extends StatelessWidget {
  const _RequiredCard({
    required this.icon,
    required this.title,
    required this.description,
    required this.state,
    required this.actionLabel,
    required this.busy,
    required this.onPressed,
    this.extra,
  });

  final IconData icon;
  final String title;
  final String description;
  final AppPermissionState state;
  final String actionLabel;
  final bool busy;
  final VoidCallback? onPressed;
  final Widget? extra;

  @override
  Widget build(BuildContext context) {
    final granted = state == AppPermissionState.granted;
    final (statusLabel, statusColor, statusIcon) = granted
        ? ('Aktif', AppTheme.successColor, Icons.check_circle)
        : state == AppPermissionState.permanentlyDenied
        ? ('Diblokir', AppTheme.errorColor, Icons.block)
        : ('Belum aktif', AppTheme.warningFg, Icons.error_outline);
    return Card(
      margin: EdgeInsets.zero,
      elevation: granted ? 0 : 2,
      color: granted ? Colors.white : AppTheme.warningSoft.withValues(alpha: 0.45),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: granted
              ? AppTheme.outline
              : statusColor.withValues(alpha: 0.55),
          width: granted ? 1 : 1.5,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: (granted ? AppTheme.successColor : AppTheme.primaryColor)
                        .withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    icon,
                    color: granted ? AppTheme.successColor : AppTheme.primaryColor,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: AppTheme.typeBody,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.ink,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        description,
                        style: const TextStyle(
                          fontSize: AppTheme.typeMeta,
                          height: 1.3,
                          color: AppTheme.textMuted,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Icon(statusIcon, size: 15, color: statusColor),
                          const SizedBox(width: 4),
                          Text(
                            statusLabel,
                            style: TextStyle(
                              fontSize: AppTheme.typeMeta,
                              fontWeight: FontWeight.w700,
                              color: statusColor,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (extra != null) ...[
              const SizedBox(height: 8),
              extra!,
            ],
            if (!granted) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: busy ? null : onPressed,
                  child: Text(actionLabel),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _GpsOffRow extends StatelessWidget {
  const _GpsOffRow({required this.onEnable});

  final VoidCallback onEnable;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: AppTheme.warningSoft,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(Icons.location_off, color: AppTheme.warningFg, size: 20),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'Lokasi HP sedang nonaktif. Aktifkan agar pelacakan berjalan.',
              style: TextStyle(fontSize: AppTheme.typeMeta),
            ),
          ),
          TextButton(
            onPressed: onEnable,
            child: const Text('Aktifkan'),
          ),
        ],
      ),
    );
  }
}

class _AutostartCard extends StatelessWidget {
  const _AutostartCard({required this.busy, required this.onPressed});

  final bool busy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: const [
                Icon(Icons.rocket_launch_outlined, color: AppTheme.primaryColor),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Autostart (disarankan)',
                    style: TextStyle(
                      fontSize: AppTheme.typeBody,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.ink,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Disarankan untuk HP Xiaomi, Realme, OPPO, Vivo.',
              style: TextStyle(fontSize: AppTheme.typeMeta, height: 1.3, color: AppTheme.textMuted),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: busy ? null : onPressed,
                child: const Text('Buka Pengaturan Aplikasi'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
