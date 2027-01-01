import 'dart:async';

import 'package:flutter/material.dart';

import 'package:dispatch_tracking/app/theme/app_theme.dart';
import 'package:dispatch_tracking/features/permissions/permission_service.dart';

/// First-launch permission explanation shown before the login screen.
///
/// The OS shows one dialog per permission, so this screen explains all of
/// them up front, reports each status honestly, and lets the user continue
/// even if something is denied (the role-aware flows re-check later).
class PermissionOnboardingScreen extends StatefulWidget {
  const PermissionOnboardingScreen({super.key, required this.onCompleted});

  static const String completedKey = 'permission_onboarding_v1';

  final Future<void> Function() onCompleted;

  @override
  State<PermissionOnboardingScreen> createState() =>
      _PermissionOnboardingScreenState();
}

class _PermissionOnboardingScreenState extends State<PermissionOnboardingScreen>
    with WidgetsBindingObserver {
  AppPermissionSnapshot? _snapshot;
  bool _busy = false;
  String? _busyLabel;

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

  Future<void> _refresh() async {
    final snapshot = await PermissionService.checkAll();
    if (!mounted) return;
    setState(() => _snapshot = snapshot);
  }

  Future<void> _requestAll() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _busyLabel = 'Meminta izin notifikasi...';
    });
    try {
      await PermissionService.requestNotifications();
      await _refresh();
      if (!mounted) return;
      setState(() => _busyLabel = 'Meminta izin kamera...');
      await PermissionService.requestCamera();
      await _refresh();
      if (!mounted) return;
      setState(() => _busyLabel = 'Meminta izin lokasi...');
      await PermissionService.requestLocation();
      await _refresh();
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyLabel = null;
        });
      }
    }
  }

  Future<void> _finish() async {
    if (_busy) return;
    await widget.onCompleted();
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = _snapshot;
    final ready = snapshot?.isReady ?? false;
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
                          Icons.verified_user_outlined,
                          size: 56,
                          color: AppTheme.primaryColor,
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Izin Aplikasi',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                            color: AppTheme.ink,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Tiga izin singkat agar aplikasi siap digunakan.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: AppTheme.typeBody,
                            height: 1.35,
                            color: AppTheme.ink.withValues(alpha: 0.8),
                          ),
                        ),
                        const SizedBox(height: 16),
                        if (snapshot == null)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 32),
                            child: Center(child: CircularProgressIndicator()),
                          )
                        else ...[
                          _PermissionCard(
                            icon: Icons.notifications_active_outlined,
                            title: 'Notifikasi',
                            description:
                                'Untuk menerima penugasan dan pemberitahuan.',
                            state: snapshot.notification,
                          ),
                          const SizedBox(height: 8),
                          _PermissionCard(
                            icon: Icons.camera_alt_outlined,
                            title: 'Kamera',
                            description:
                                'Untuk foto bukti pengambilan dan serah '
                                'terima.',
                            state: snapshot.camera,
                          ),
                          const SizedBox(height: 8),
                          _PermissionCard(
                            icon: Icons.location_on_outlined,
                            title: 'Lokasi',
                            description:
                                'Untuk pembaruan lokasi kerja saat akun aktif.',
                            state: snapshot.location,
                            extra: snapshot.location ==
                                    AppPermissionState.granted &&
                                !snapshot.locationServiceEnabled
                                ? _GpsOffNotice(
                                    onEnable: () async {
                                      await PermissionService
                                          .openLocationSettings();
                                      await _refresh();
                                    },
                                  )
                                : null,
                          ),
                          if (snapshot.hasPermanentlyDenied) ...[
                            const SizedBox(height: 12),
                            OutlinedButton.icon(
                              onPressed: () async {
                                await PermissionService.openAppSettings();
                              },
                              icon: const Icon(Icons.settings),
                              label: const Text(
                                'Buka Pengaturan Aplikasi',
                              ),
                            ),
                          ],
                        ],
                        const SizedBox(height: 12),
                        Text(
                          'Izin dapat diubah di Pengaturan > Aplikasi > '
                          'DIW Tracking > Izin.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            color: AppTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FilledButton.icon(
                        onPressed: _busy
                            ? null
                            : (ready ? _finish : _requestAll),
                        icon: _busy
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                  color: Colors.white,
                                ),
                              )
                            : Icon(
                                ready
                                    ? Icons.arrow_forward
                                    : Icons.verified_user_outlined,
                              ),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(52),
                        ),
                        label: Text(
                          _busy
                              ? (_busyLabel ?? 'Meminta izin...')
                              : (ready
                                    ? 'Lanjut ke Login'
                                    : 'Izinkan Semua'),
                        ),
                      ),
                      const SizedBox(height: 4),
                      TextButton(
                        onPressed: _busy ? null : _finish,
                        child: const Text('Lewati dulu'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PermissionCard extends StatelessWidget {
  const _PermissionCard({
    required this.icon,
    required this.title,
    required this.description,
    required this.state,
    this.extra,
  });

  final IconData icon;
  final String title;
  final String description;
  final AppPermissionState state;
  final Widget? extra;

  @override
  Widget build(BuildContext context) {
    final (label, color, statusIcon) = switch (state) {
      AppPermissionState.granted => (
        'Diizinkan',
        AppTheme.successColor,
        Icons.check_circle,
      ),
      AppPermissionState.denied => (
        'Belum diizinkan',
        AppTheme.warningFg,
        Icons.error_outline,
      ),
      AppPermissionState.permanentlyDenied => (
        'Diblokir',
        AppTheme.errorColor,
        Icons.block,
      ),
      AppPermissionState.unavailable => (
        'Tidak tersedia di perangkat ini',
        AppTheme.textMuted,
        Icons.info_outline,
      ),
    };

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: AppTheme.primaryColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, color: AppTheme.primaryColor),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 16,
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
                          Icon(statusIcon, size: 16, color: color),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              label,
                              style: TextStyle(
                                fontSize: AppTheme.typeMeta,
                                fontWeight: FontWeight.w700,
                                color: color,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (extra != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: extra!,
              ),
          ],
        ),
      ),
    );
  }
}

class _GpsOffNotice extends StatelessWidget {
  const _GpsOffNotice({required this.onEnable});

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
              style: TextStyle(fontSize: AppTheme.typeMeta, color: Colors.black87),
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
