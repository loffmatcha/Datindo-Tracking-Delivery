import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import 'package:dispatch_tracking/core/constants/app_constants.dart';
import 'package:dispatch_tracking/core/services/location_platform.dart';
import 'package:dispatch_tracking/core/services/location_tracking_state.dart';
import 'package:dispatch_tracking/features/tracking/data/tracking_repository.dart';

/// Single driver GPS publisher.
///
/// This service is the only place that reads the device location and writes to
/// the existing `locations` table. It is deliberately independent of tasks:
/// authentication controls its lifecycle, not task status.
///
/// Guarantees:
/// - At most one position stream exists. Starting twice for the same driver is
///   a no-op; switching drivers stops the previous stream first.
/// - [stopTracking] bumps a session generation, so a callback that resolves
///   after logout (including a slow permission prompt) cannot publish.
/// - Writes are coalesced naturally: a failed `updateLocation` is not queued,
///   so the next valid position becomes the latest state instead of replaying
///   a backlog of stale coordinates.
/// - The last known row is intentionally preserved on stop. Deleting it would
///   make the driver look like they never shared a location; the admin
///   freshness rules mark it stale instead.
class LocationService {
  final TrackingRepository _trackingRepository;
  final LocationPlatform _platform;

  StreamSubscription<Position>? _positionStreamSubscription;
  String? _currentDriverId;
  LocationTrackingState _state = LocationTrackingState.stopped;
  String? _lastError;

  /// Monotonic session guard. Every start/stop invalidates older async work.
  int _sessionGeneration = 0;
  Future<bool>? _pendingStart;
  String? _pendingDriverId;
  bool _disposed = false;

  /// Notifies the owning provider that [state] or [lastError] changed.
  VoidCallback? onStateChanged;

  /// Latest position from the existing publisher. Consumed read-only by the
  /// evidence camera overlay so it can reuse the Phase 3.1 fix instead of
  /// opening a second GPS stream. Cleared when tracking stops.
  final ValueNotifier<Position?> latestPosition = ValueNotifier<Position?>(
    null,
  );

  LocationService({
    required TrackingRepository trackingRepository,
    LocationPlatform platform = const GeolocatorLocationPlatform(),
  }) : _trackingRepository = trackingRepository,
       _platform = platform;

  LocationTrackingState get state => _state;
  String? get lastError => _lastError;

  /// True while a position subscription exists, including while the stream
  /// reports a temporary error. [state] carries the user-facing condition.
  bool get isTracking => _positionStreamSubscription != null;

  String? get currentDriverId => _currentDriverId;

  /// Starts the publisher for [driverId], requesting permission if needed.
  ///
  /// Concurrent calls share one operation, so duplicate authentication events
  /// cannot open two streams.
  Future<bool> startTracking(String driverId) {
    if (_disposed) return Future<bool>.value(false);

    final pending = _pendingStart;
    if (pending != null) {
      // Same driver: share the in-flight permission/start operation.
      if (_pendingDriverId == driverId) return pending;
      // Different driver: invalidate the old attempt and start the new one
      // immediately instead of waiting for a prompt that no longer applies.
      _sessionGeneration++;
    }

    final operation = _startTracking(driverId);
    _pendingStart = operation;
    _pendingDriverId = driverId;
    unawaited(
      operation.whenComplete(() {
        if (identical(_pendingStart, operation)) {
          _pendingStart = null;
          _pendingDriverId = null;
        }
      }),
    );
    return operation;
  }

  Future<bool> _startTracking(String driverId) async {
    if (_currentDriverId == driverId && isTracking) {
      // A temporary stream error is recoverable by rebuilding the one stream.
      if (_state != LocationTrackingState.serviceError) return true;
    }

    if (_currentDriverId != null || _positionStreamSubscription != null) {
      await _stopInternal();
    }
    if (_disposed) return false;

    final generation = ++_sessionGeneration;
    _lastError = null;
    _setState(LocationTrackingState.requestingPermission);

    try {
      if (!await _platform.isLocationServiceEnabled()) {
        if (generation != _sessionGeneration) return false;
        _lastError = 'Layanan lokasi perangkat tidak aktif.';
        _setState(LocationTrackingState.locationDisabled);
        return false;
      }

      var permission = await _platform.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await _platform.requestPermission();
      }

      // Logout, account switch, or an explicit stop while the permission
      // dialog was open invalidates this attempt.
      if (generation != _sessionGeneration) return false;

      if (permission == LocationPermission.deniedForever) {
        _lastError = 'Izin lokasi diblokir. Buka pengaturan aplikasi.';
        _setState(LocationTrackingState.permissionDeniedForever);
        return false;
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.unableToDetermine) {
        _lastError = 'Izin lokasi belum diberikan.';
        _setState(LocationTrackingState.permissionDenied);
        return false;
      }

      _currentDriverId = driverId;
      _setState(LocationTrackingState.starting);

      final subscription = _platform
          .getPositionStream(locationSettings: _locationSettings())
          .listen(
            (position) => _publish(generation, driverId, position),
            onError: (Object error) => _handleStreamError(generation, error),
            cancelOnError: false,
          );

      if (generation != _sessionGeneration || _disposed) {
        await subscription.cancel();
        return false;
      }

      _positionStreamSubscription = subscription;
      _setState(LocationTrackingState.tracking);
      return true;
    } catch (_) {
      if (generation == _sessionGeneration) {
        _lastError = 'Layanan lokasi gagal dimulai.';
        _setState(LocationTrackingState.serviceError);
      }
      return false;
    }
  }

  void _publish(int generation, String driverId, Position position) {
    if (_disposed ||
        generation != _sessionGeneration ||
        _currentDriverId != driverId) {
      return;
    }

    // Reject simulated/mock locations: never surface or publish them.
    if (position.isMocked) return;

    _updateLatestPosition(position);

    if (_state == LocationTrackingState.serviceError) {
      _lastError = null;
      _setState(LocationTrackingState.tracking);
    }

    unawaited(
      _writeLocation(
        driverId: driverId,
        latitude: position.latitude,
        longitude: position.longitude,
      ),
    );
  }

  /// Keeps the best *fresh* fix for the evidence camera.
  ///
  /// Fused location can emit a fresh Wi-Fi/cell fix (e.g. 56 m) seconds after
  /// a good GNSS fix (e.g. 5 m). The newest fix is therefore not necessarily
  /// the best one to stamp on evidence. Replace the stored fix only when the
  /// incoming fix is at least as accurate, or when the stored fix is older
  /// than [AppConstants.latestFixReplacementAge]. Replayed/cached fixes that
  /// are significantly older than the stored fix are ignored.
  void _updateLatestPosition(Position position) {
    final current = latestPosition.value;
    if (current == null) {
      latestPosition.value = position;
      return;
    }

    final ageDifference = position.timestamp.difference(current.timestamp);
    if (ageDifference.isNegative &&
        ageDifference.abs() > AppConstants.latestFixReplacementAge) {
      return;
    }

    final isAtLeastAsAccurate = position.accuracy <= current.accuracy;
    final currentIsStale =
        ageDifference >= AppConstants.latestFixReplacementAge;
    if (isAtLeastAsAccurate || currentIsStale) {
      latestPosition.value = position;
    }
  }

  Future<void> _writeLocation({
    required String driverId,
    required double latitude,
    required double longitude,
  }) async {
    try {
      await _trackingRepository.updateLocation(
        driverId: driverId,
        latitude: latitude,
        longitude: longitude,
      );
    } catch (_) {
      // Offline or a failed request: do not queue a backlog. The next valid
      // position becomes the latest state on recovery.
    }
  }

  void _handleStreamError(int generation, Object error) {
    if (_disposed || generation != _sessionGeneration) return;
    _lastError = 'GPS sementara tidak tersedia. Mencoba lagi...';
    _setState(LocationTrackingState.serviceError);
  }

  LocationSettings _locationSettings() {
    if (defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: LocationAccuracy.bestForNavigation, // Dipetakan ke PRIORITY_HIGH_ACCURACY di Android
        distanceFilter: 0,
        forceLocationManager: false, // Fused Location Provider (GNSS + WiFi/sel + akselerasi)
        intervalDuration: const Duration(
          seconds: AppConstants.locationUpdateIntervalSeconds,
        ),
        // Geolocator must itself run a foreground service while the stream is
        // active. Without it Android stops location updates as soon as the
        // app is backgrounded (even if the process is still alive), which
        // made tracking only work while the driver had the app open. The
        // separate BackgroundKeeper only takes over after the app is swiped
        // and the UI heartbeat stops.
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'Dispatch Tracking Berjalan',
          notificationText:
              'Live Tracking Online.',
          notificationChannelName: 'Lokasi Aktif',
          enableWakeLock: true,
          enableWifiLock: true,
          setOngoing: true,
        ),
      );
    }

    if (defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.macOS) {
      return AppleSettings(
        accuracy: LocationAccuracy.high,
        activityType: ActivityType.automotiveNavigation,
        distanceFilter: 0,
        pauseLocationUpdatesAutomatically: true,
        showBackgroundLocationIndicator: true,
      );
    }

    return const LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 0,
    );
  }

  /// Stops the publisher. Safe to call repeatedly.
  Future<void> stopTracking() async {
    if (_disposed) return;
    if (_state == LocationTrackingState.stopped &&
        _positionStreamSubscription == null &&
        _currentDriverId == null) {
      return;
    }

    _setState(LocationTrackingState.stopping);
    await _stopInternal();
    _setState(LocationTrackingState.stopped);
  }

  Future<void> _stopInternal() async {
    // Invalidate every in-flight permission prompt and position callback
    // before cancelling, so none of them can write after this point.
    _sessionGeneration++;
    _pendingStart = null;
    _pendingDriverId = null;
    final subscription = _positionStreamSubscription;
    _positionStreamSubscription = null;
    _currentDriverId = null;
    latestPosition.value = null;
    if (subscription != null) {
      await subscription.cancel();
    }
  }

  /// Re-runs the permission + start flow after the driver grants access or
  /// enables location services.
  Future<bool> retry(String driverId) => startTracking(driverId);

  Future<bool> openAppSettings() => _platform.openAppSettings();

  Future<bool> openLocationSettings() => _platform.openLocationSettings();

  void _setState(LocationTrackingState state) {
    if (_disposed) return;
    _state = state;
    onStateChanged?.call();
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _sessionGeneration++;
    final subscription = _positionStreamSubscription;
    _positionStreamSubscription = null;
    _currentDriverId = null;
    if (subscription != null) {
      unawaited(subscription.cancel());
    }
    latestPosition.value = null;
    latestPosition.dispose();
    onStateChanged = null;
  }
}
