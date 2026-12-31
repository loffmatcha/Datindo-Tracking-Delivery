import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:dispatch_tracking/core/utils/sync_log.dart';
import 'package:dispatch_tracking/core/services/background_keeper.dart';
import 'package:dispatch_tracking/core/services/location_service.dart';
import 'package:dispatch_tracking/core/services/location_tracking_state.dart';
import 'package:dispatch_tracking/features/auth/domain/user_model.dart';
import 'package:dispatch_tracking/features/tracking/data/tracking_repository.dart';
import 'package:dispatch_tracking/features/tracking/domain/driver_location_model.dart';

/// Tracking state provider for live location.
///
/// Owns two independent concerns:
/// - the authenticated driver's GPS publisher lifecycle (auth-driven), and
/// - the Realtime location subscriptions used by navigation and the admin map.
///
/// Task state never starts or stops the publisher. [reconcileTrackingForUser]
/// is the single authoritative entry point called when the auth session
/// changes (login, restored session, logout, account switch).
class TrackingProvider extends ChangeNotifier {
  final TrackingRepository _trackingRepository;
  final LocationService _locationService;

  Map<String, DriverLocation> _allLocations = {};
  DriverLocation? _driverLocation;
  bool _isTracking = false;
  String? _error;
  StreamSubscription? _allLocationsSubscription;
  Timer? _locPollTimer;
  Timer? _locRetryTimer;
  StreamSubscription? _driverLocationSubscription;
  int _allLocationsGeneration = 0;
  int _driverLocationGeneration = 0;
  int _authGeneration = 0;
  String? _driverLocationDriverId;
  String? _trackedDriverId;
  bool _disposed = false;

  TrackingProvider({
    required TrackingRepository trackingRepository,
    required LocationService locationService,
  }) : _trackingRepository = trackingRepository,
       _locationService = locationService {
    _locationService.onStateChanged = _onLocationStateChanged;
  }

  Map<String, DriverLocation> get allLocations => _allLocations;
  DriverLocation? get driverLocation => _driverLocation;
  bool get isTracking => _isTracking;
  String? get error => _error;

  LocationTrackingState get locationState => _locationService.state;
  String? get locationError => _locationService.lastError;
  String? get trackedDriverId => _trackedDriverId;

  /// Reconciles the publisher with the current authenticated user.
  ///
  /// - Driver: starts exactly once for that id and keeps running until logout
  ///   or session change, regardless of task status.
  /// - Admin / unauthenticated: ensures no publisher is running.
  ///
  /// Safe to call repeatedly. A newer call invalidates older async work.
  Future<void> reconcileTrackingForUser(AppUser? user) async {
    if (_disposed) return;

    final generation = ++_authGeneration;

    if (user == null || !user.isDriver) {
      await _stopPublisher();
      return;
    }

    if (_trackedDriverId == user.id) {
      // The service is the authority on whether a stream actually exists. The
      // cached provider flag can go stale when the OS stops the foreground
      // service while the app is backgrounded; trusting it here would make a
      // resume-from-background a silent no-op and leave the driver invisible.
      if (_locationService.isTracking) {
        _isTracking = true;
        unawaited(BackgroundKeeper.start());
        return;
      }
      // A start or stop is already in flight; do not race it with a second one.
      final state = _locationService.state;
      if (state == LocationTrackingState.requestingPermission ||
          state == LocationTrackingState.starting ||
          state == LocationTrackingState.stopping) {
        return;
      }
    }

    if (_trackedDriverId != null && _trackedDriverId != user.id) {
      // Switching accounts: stop the previous driver before starting the new
      // one so Driver A's stream can never publish under Driver B.
      await _stopPublisher();
      if (generation != _authGeneration || _disposed) return;
    }

    _trackedDriverId = user.id;
    final started = await _locationService.startTracking(user.id);
    if (_disposed) return;

    if (generation != _authGeneration) {
      // A newer session decision owns the publisher. That decision already
      // stopped or replaced this attempt; do not interfere with it here.
      return;
    }

    _isTracking = started;
    _error = started ? null : _messageForState(_locationService.state);
    if (started) unawaited(BackgroundKeeper.start());
    notifyListeners();
  }

  /// Starts tracking for a driver.
  ///
  /// Prefer [reconcileTrackingForUser] outside of an authenticated context.
  /// The underlying service is idempotent, so this never opens a second
  /// stream for the same driver.
  Future<bool> startTracking(String driverId) async {
    if (_disposed) return false;
    _trackedDriverId = driverId;
    final success = await _locationService.startTracking(driverId);
    if (_disposed) return success;

    _isTracking = success;
    _error = success ? null : _messageForState(_locationService.state);
    if (success) unawaited(BackgroundKeeper.start());
    notifyListeners();
    return success;
  }

  /// Retries the permission/start flow after the driver grants access.
  Future<bool> retryTracking(String driverId) {
    _error = null;
    return startTracking(driverId);
  }

  /// Reconciles after returning from the background or from system settings.
  ///
  /// Only recovery states are retried automatically; a permanently denied
  /// permission is left alone so the OS settings flow is not replaced by a
  /// dialog that can never appear.
  Future<void> resumeTrackingForUser(AppUser? user) async {
    if (_disposed || user == null || !user.isDriver) return;
    if (_locationService.isTracking) return;

    switch (_locationService.state) {
      case LocationTrackingState.permissionDenied:
      case LocationTrackingState.locationDisabled:
      case LocationTrackingState.serviceError:
      case LocationTrackingState.stopped:
        await reconcileTrackingForUser(user);
      case LocationTrackingState.requestingPermission:
      case LocationTrackingState.starting:
      case LocationTrackingState.tracking:
      case LocationTrackingState.permissionDeniedForever:
      case LocationTrackingState.stopping:
        return;
    }
  }

  /// Registers the existing admin Realtime subscription, independent of any
  /// driver publisher or task state.
  Future<void> listenToAllLocations() async {
    final generation = ++_allLocationsGeneration;
    final locations = await _trackingRepository.getAllLocations();
    if (generation != _allLocationsGeneration || _disposed) return;

    _allLocations = locations;
    notifyListeners();

    _allLocationsSubscription?.cancel();
    _allLocationsSubscription = _trackingRepository
        .getAllLocationsStream()
        .listen(
          (locationsStream) {
            if (_disposed) return;
            _allLocations = locationsStream;
            syncLog('stream', 'lokasi n=${locationsStream.length}');
            notifyListeners();
          },
          onError: (e) {
            debugPrint(
              'Realtime all locations stream error '
              '(falling back to initial data): $e',
            );
            _scheduleLocationResubscribe();
          },
          onDone: _scheduleLocationResubscribe,
        );

    // Jaring pengaman: ambil posisi terbaru tiap 10 detik.
    _locPollTimer?.cancel();
    _locPollTimer = Timer.periodic(const Duration(seconds: 10), (_) async {
      if (_disposed || _allLocationsSubscription == null) return;
      final fresh = await _trackingRepository.getAllLocations();
      if (_disposed || fresh.isEmpty) return;
      if (_locSignature(fresh) != _locSignature(_allLocations)) {
        _allLocations = fresh;
        syncLog('poll', 'lokasi BERUBAH n=${fresh.length}');
        notifyListeners();
      }
    });
  }

  String _locSignature(Map<String, DriverLocation> m) {
    final keys = m.keys.toList()..sort();
    return keys.map((k) => '$k@${m[k]!.updatedAt.millisecondsSinceEpoch}').join(';');
  }

  void _scheduleLocationResubscribe() {
    if (_locRetryTimer != null || _disposed) return;
    _locRetryTimer = Timer(const Duration(seconds: 5), () {
      _locRetryTimer = null;
      if (!_disposed) listenToAllLocations();
    });
  }

  /// Listen to a single driver's location.
  ///
  /// Calling this again for the same driver is a no-op, so a screen rebuild
  /// cannot open a second Realtime subscription. A different driver replaces
  /// the previous subscription and clears the stale location first.
  Future<void> listenToDriverLocation(String driverId) async {
    if (_driverLocationDriverId == driverId &&
        _driverLocationSubscription != null) {
      return;
    }

    final generation = ++_driverLocationGeneration;
    _driverLocationDriverId = driverId;
    _driverLocation = null;

    final location = await _trackingRepository.getDriverLocation(driverId);
    if (generation != _driverLocationGeneration || _disposed) return;

    _driverLocation = location;
    notifyListeners();

    _driverLocationSubscription?.cancel();
    _driverLocationSubscription = _trackingRepository
        .getDriverLocationStream(driverId)
        .listen(
          (locationStream) {
            if (_disposed) return;
            _driverLocation = locationStream;
            notifyListeners();
          },
          onError: (e) {
            debugPrint(
              'Realtime driver location stream error '
              '(falling back to initial data): $e',
            );
          },
        );
  }

  /// Stops the driver-location listener without touching the admin listener.
  ///
  /// The generation bump also prevents a pending initial fetch from
  /// subscribing after the navigation screen has been disposed.
  void stopListeningToDriverLocation() {
    _driverLocationGeneration++;
    _driverLocationSubscription?.cancel();
    _driverLocationSubscription = null;
    _driverLocationDriverId = null;
    _driverLocation = null;
  }

  /// Stops the GPS publisher and prevents any later callback from writing.
  /// Safe to call repeatedly and after the auth session is already gone.
  Future<void> stopTracking() async {
    if (_disposed) return;
    _authGeneration++;
    await _stopPublisher();
  }

  Future<void> _stopPublisher() async {
    _trackedDriverId = null;
    await BackgroundKeeper.stop();
    await _locationService.stopTracking();
    if (_disposed) return;
    _isTracking = false;
    if (_error != null) _error = null;
    notifyListeners();
  }

  void _onLocationStateChanged() {
    if (_disposed) return;
    _isTracking = _locationService.isTracking;
    final message = _messageForState(_locationService.state);
    if (message != null) {
      _error = message;
    } else if (_locationService.state == LocationTrackingState.tracking) {
      _error = null;
    }
    notifyListeners();
  }

  String? _messageForState(LocationTrackingState state) {
    switch (state) {
      case LocationTrackingState.permissionDenied:
        return 'Izin lokasi belum diberikan. Admin tidak dapat melihat '
            'posisi Anda.';
      case LocationTrackingState.permissionDeniedForever:
        return 'Izin lokasi diblokir. Buka pengaturan aplikasi untuk '
            'mengaktifkannya.';
      case LocationTrackingState.locationDisabled:
        return 'Layanan lokasi perangkat tidak aktif.';
      case LocationTrackingState.serviceError:
        return _locationService.lastError ?? 'GPS sementara tidak tersedia.';
      case LocationTrackingState.stopped:
      case LocationTrackingState.requestingPermission:
      case LocationTrackingState.starting:
      case LocationTrackingState.tracking:
      case LocationTrackingState.stopping:
        return null;
    }
  }

  Future<bool> openAppSettings() => _locationService.openAppSettings();

  Future<bool> openLocationSettings() =>
      _locationService.openLocationSettings();

  void clearError() {
    _error = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _authGeneration++;
    _allLocationsGeneration++;
    _driverLocationGeneration++;
    _allLocationsSubscription?.cancel();
    _driverLocationSubscription?.cancel();
    _locPollTimer?.cancel();
    _locRetryTimer?.cancel();
    _locationService.onStateChanged = null;
    _locationService.dispose();
    super.dispose();
  }
}
