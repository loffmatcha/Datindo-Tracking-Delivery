import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:dispatch_tracking/core/constants/app_constants.dart';
import 'package:dispatch_tracking/features/tracking/data/tracking_repository.dart';

/// Background location service for driver tracking.
class LocationService {
  final TrackingRepository _trackingRepository;
  StreamSubscription<Position>? _positionStreamSubscription;
  bool _isTracking = false;
  String? _currentDriverId;

  LocationService({required TrackingRepository trackingRepository})
      : _trackingRepository = trackingRepository;

  bool get isTracking => _isTracking;

  /// Request location permissions.
  Future<bool> requestPermission() async {
    bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      return false;
    }

    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) {
        return false;
      }
    }

    if (permission == LocationPermission.deniedForever) {
      return false;
    }

    return true;
  }

  /// Start persistent location tracking.
  Future<bool> startTracking(String driverId) async {
    if (_isTracking) return true;

    final hasPermission = await requestPermission();
    if (!hasPermission) return false;

    _currentDriverId = driverId;
    _isTracking = true;

    // Use AndroidSettings for true background location via Foreground Service
    late LocationSettings locationSettings;
    
    if (defaultTargetPlatform == TargetPlatform.android) {
      locationSettings = AndroidSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 0,
        forceLocationManager: true,
        intervalDuration: const Duration(seconds: AppConstants.locationUpdateIntervalSeconds),
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationText: "Aplikasi sedang melacak lokasi Anda untuk tugas aktif.",
          notificationTitle: "Dispatch Tracking Berjalan",
          enableWakeLock: true,
        ),
      );
    } else if (defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.macOS) {
      locationSettings = AppleSettings(
        accuracy: LocationAccuracy.high,
        activityType: ActivityType.automotiveNavigation,
        distanceFilter: 0,
        pauseLocationUpdatesAutomatically: true,
        showBackgroundLocationIndicator: true,
      );
    } else {
      locationSettings = const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 0,
      );
    }

    _positionStreamSubscription = Geolocator.getPositionStream(
      locationSettings: locationSettings,
    ).listen(
      (Position position) async {
        if (_currentDriverId != null) {
          try {
            await _trackingRepository.updateLocation(
              driverId: _currentDriverId!,
              latitude: position.latitude,
              longitude: position.longitude,
            );
          } catch (_) {
            // Log silent error for background task
          }
        }
      },
      onError: (e) {
        // Log stream error
      },
    );

    return true;
  }

  /// Stop tracking.
  Future<void> stopTracking() async {
    await _positionStreamSubscription?.cancel();
    _positionStreamSubscription = null;
    _isTracking = false;

    if (_currentDriverId != null) {
      try {
        await _trackingRepository.stopTracking(_currentDriverId!);
      } catch (_) {}
    }
    _currentDriverId = null;
  }



  void dispose() {
    stopTracking();
  }
}
