import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:dispatch_tracking/core/constants/supabase_config.dart';
import 'package:dispatch_tracking/core/utils/app_time.dart';

bool get _supported =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Penjaga latar belakang (Android).
///
/// Service bawaan geolocator ikut mati ketika aplikasi di-swipe dari recent
/// apps. Kelas ini menjalankan service terpisah (flutter_foreground_task) yang
/// memiliki isolate Dart sendiri, sehingga posisi tetap terkirim walau
/// tampilan aplikasi sudah tertutup.
///
/// Prinsip: TIDAK mengubah jalur pengiriman yang sudah ada.
///  - Selama aplikasi hidup, pengirim lama (LocationService) tetap satu-satunya
///    yang mengirim. Penjaga hanya "standby" (tidak membuka koneksi sendiri).
///  - Aplikasi mengirim detak ("hb") tiap 10 detik. Jika detak berhenti >45
///    detik (aplikasi di-swipe / dibekukan sistem), penjaga mengambil alih dan
///    mengirim posisi tiap 15 detik memakai sesi login yang tersimpan.
///  - Begitu aplikasi hidup lagi, penjaga melepas koneksinya dan standby.
class BackgroundKeeper {
  BackgroundKeeper._();

  static Timer? _beatTimer;
  static bool _initialized = false;
  static const _batteryAskedKey = 'bg_battery_asked_v1';

  /// Panggil sekali di main(), sebelum runApp.
  static void initCommunication() {
    if (!_supported) return;
    try {
      FlutterForegroundTask.initCommunicationPort();
    } catch (e) {
      debugPrint('BackgroundKeeper.initCommunication: $e');
    }
  }

  static void _init() {
    if (_initialized) return;
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'dispatch_keeper',
        channelName: 'Layanan aplikasi',
        channelDescription: 'Menjaga aplikasi tetap berjalan selama jam kerja.',
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.repeat(6000),
        autoRunOnBoot: false,
        autoRunOnMyPackageReplaced: false,
        allowWakeLock: true,
        allowWifiLock: true,
        allowAutoRestart: true,
        stopWithTask: false,
      ),
    );
    _initialized = true;
  }

  /// Menyalakan penjaga. Aman dipanggil berulang. Harus dipanggil saat
  /// aplikasi terlihat (izin lokasi sudah diberikan).
  static Future<void> start() async {
    if (!_supported) return;
    try {
      _init();
      if (!await FlutterForegroundTask.isRunningService) {
        final result = await FlutterForegroundTask.startService(
          serviceId: 4101,
          serviceTypes: [ForegroundServiceTypes.location],
          notificationTitle: 'Dispatch & Tracking',
          notificationText: 'Aplikasi aktif selama jam kerja.',
          callback: keeperCallback,
        );
        if (result is ServiceRequestFailure) {
          debugPrint('BackgroundKeeper.start: $result');
        }
      }
      _startBeat();
    } catch (e) {
      debugPrint('BackgroundKeeper.start: $e');
    }
  }

  /// Mematikan penjaga (logout / berhenti tracking).
  static Future<void> stop() async {
    if (!_supported) return;
    _beatTimer?.cancel();
    _beatTimer = null;
    try {
      if (await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.stopService();
      }
    } catch (e) {
      debugPrint('BackgroundKeeper.stop: $e');
    }
  }

  static void _startBeat() {
    _beatTimer?.cancel();
    void beat() {
      try {
        FlutterForegroundTask.sendDataToTask('hb');
      } catch (_) {}
    }

    beat();
    _beatTimer = Timer.periodic(const Duration(seconds: 3), (_) => beat());
  }

  /// True when the OS will not optimize (kill) this app's background work.
  /// Non-Android platforms do not need this exemption.
  static Future<bool> isBatteryOptimizationIgnored() async {
    if (!_supported) return true;
    try {
      return await FlutterForegroundTask.isIgnoringBatteryOptimizations;
    } catch (e) {
      debugPrint('BackgroundKeeper.batteryCheck: $e');
      return false;
    }
  }

  /// True when the driver should be asked (once per install) to allow the
  /// app to run in the background without battery optimization killing it.
  static Future<bool> shouldAskBatteryOptimization() async {
    if (!_supported) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_batteryAskedKey) ?? false) return false;
      if (await FlutterForegroundTask.isIgnoringBatteryOptimizations) {
        return false;
      }
      return true;
    } catch (e) {
      debugPrint('BackgroundKeeper.batteryCheck: $e');
      return false;
    }
  }

  /// Marks the one-time explanation dialog as already shown.
  static Future<void> markBatteryPromptSeen() async {
    if (!_supported) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_batteryAskedKey, true);
    } catch (e) {
      debugPrint('BackgroundKeeper.batteryMark: $e');
    }
  }

  /// Opens the system dialog to exempt the app from battery optimization.
  static Future<void> requestBatteryOptimizationExemption() async {
    if (!_supported) return;
    try {
      await FlutterForegroundTask.requestIgnoreBatteryOptimization();
    } catch (e) {
      debugPrint('BackgroundKeeper.batteryRequest: $e');
    }
  }
}

/// Entry point isolate service. Harus top-level.
@pragma('vm:entry-point')
void keeperCallback() {
  FlutterForegroundTask.setTaskHandler(_KeeperHandler());
}

class _KeeperHandler extends TaskHandler {
  /// The UI isolate heartbeats every 3s. A shorter timeout means the keeper
  /// takes over quickly after the app is swiped away.
  static const _uiTimeout = Duration(seconds: 10);

  DateTime _lastBeat = DateTime.now();
  bool _clientUp = false;
  bool _busy = false;

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    // Beri waktu aplikasi untuk mengirim detak pertamanya.
    _lastBeat = DateTime.now();
  }

  @override
  void onReceiveData(Object data) {
    if (data == 'hb') _lastBeat = DateTime.now();
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    if (_busy) return;
    _busy = true;
    _tick().whenComplete(() => _busy = false);
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    await _releaseClient();
  }

  Future<void> _tick() async {
    try {
      final uiAlive = DateTime.now().difference(_lastBeat) < _uiTimeout;
      if (uiAlive) {
        // Aplikasi hidup: pengirim lama yang bekerja. Lepas koneksi sendiri
        // supaya tidak ada dua pihak yang memperbarui token login.
        await _releaseClient();
        return;
      }
      await _publishOnce();
    } catch (e) {
      debugPrint('KeeperHandler._tick: $e');
    }
  }

  Future<bool> _ensureClient() async {
    if (_clientUp) return true;
    try {
      // Baca ulang sesi terbaru yang disimpan aplikasi.
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      await Supabase.initialize(
        url: SupabaseConfig.url,
        publishableKey: SupabaseConfig.publishableKey,
      );
      _clientUp = true;
      return true;
    } catch (e) {
      debugPrint('KeeperHandler.ensureClient: $e');
      return false;
    }
  }

  Future<void> _releaseClient() async {
    if (!_clientUp) return;
    try {
      await Supabase.instance.dispose();
    } catch (_) {}
    _clientUp = false;
  }

  Future<void> _publishOnce() async {
    if (!await _ensureClient()) return;

    final client = Supabase.instance.client;
    var user = client.auth.currentUser;
    for (var i = 0; i < 5 && user == null; i++) {
      // Session recovery after Supabase.initialize can complete asynchronously
      // in a fresh isolate. Give it a moment instead of assuming logout —
      // stopping the service here used to kill tracking permanently.
      await Future<void>.delayed(const Duration(milliseconds: 300));
      user = client.auth.currentUser;
    }
    if (user == null) {
      // Keep the service alive; the next tick retries. Logout explicitly
      // calls BackgroundKeeper.stop().
      return;
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever ||
        permission == LocationPermission.unableToDetermine) {
      return;
    }
    if (!await Geolocator.isLocationServiceEnabled()) return;

    final position = await Geolocator.getCurrentPosition(
      locationSettings: AndroidSettings(
        accuracy: LocationAccuracy.high,
        forceLocationManager: false,
        timeLimit: const Duration(seconds: 12),
      ),
    );

    // Reject simulated/mock locations.
    if (position.isMocked) return;

    await client.from('locations').upsert({
      'driver_id': user.id,
      'latitude': position.latitude,
      'longitude': position.longitude,
      'updated_at': AppTime.nowUtcIso(),
    });
  }
}
