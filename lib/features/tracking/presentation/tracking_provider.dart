import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:dispatch_tracking/core/services/location_service.dart';
import 'package:dispatch_tracking/features/tracking/data/tracking_repository.dart';
import 'package:dispatch_tracking/features/tracking/domain/driver_location_model.dart';

/// Tracking state provider for live location.
class TrackingProvider extends ChangeNotifier {
  final TrackingRepository _trackingRepository;
  final LocationService _locationService;

  Map<String, DriverLocation> _allLocations = {};
  DriverLocation? _driverLocation;
  bool _isTracking = false;
  String? _error;
  StreamSubscription? _allLocationsSubscription;
  StreamSubscription? _driverLocationSubscription;

  TrackingProvider({
    required TrackingRepository trackingRepository,
    required LocationService locationService,
  })  : _trackingRepository = trackingRepository,
        _locationService = locationService;

  Map<String, DriverLocation> get allLocations => _allLocations;
  DriverLocation? get driverLocation => _driverLocation;
  bool get isTracking => _isTracking;
  String? get error => _error;

  /// Start tracking for a driver.
  Future<bool> startTracking(String driverId) async {
    final success = await _locationService.startTracking(driverId);
    if (success) {
      _isTracking = true;
      _error = null;
      notifyListeners();
    } else {
      _error = 'Tidak dapat mengakses lokasi. Periksa izin lokasi.';
      notifyListeners();
    }
    return success;
  }

  /// Stop tracking.
  Future<void> stopTracking() async {
    await _locationService.stopTracking();
    _isTracking = false;
    notifyListeners();
  }

  /// Listen to all driver locations (Admin map).
  Future<void> listenToAllLocations() async {
    final locations = await _trackingRepository.getAllLocations();
    _allLocations = locations;
    notifyListeners();

    _allLocationsSubscription?.cancel();
    _allLocationsSubscription = _trackingRepository.getAllLocationsStream().listen(
      (locationsStream) {
        _allLocations = locationsStream;
        notifyListeners();
      },
      onError: (e) {
        print('Realtime all locations stream error (falling back to initial data): $e');
      },
    );
  }

  /// Listen to a single driver's location.
  Future<void> listenToDriverLocation(String driverId) async {
    final location = await _trackingRepository.getDriverLocation(driverId);
    _driverLocation = location;
    notifyListeners();

    _driverLocationSubscription?.cancel();
    _driverLocationSubscription =
        _trackingRepository.getDriverLocationStream(driverId).listen(
      (locationStream) {
        _driverLocation = locationStream;
        notifyListeners();
      },
      onError: (e) {
        print('Realtime driver location stream error (falling back to initial data): $e');
      },
    );
  }

  void clearError() {
    _error = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _allLocationsSubscription?.cancel();
    _driverLocationSubscription?.cancel();
    _locationService.dispose();
    super.dispose();
  }
}
