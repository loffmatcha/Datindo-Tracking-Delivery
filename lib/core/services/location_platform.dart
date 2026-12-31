import 'package:geolocator/geolocator.dart';

/// Thin seam over the Geolocator plugin.
///
/// Keeping permission and stream access behind this interface lets the
/// tracking lifecycle be unit tested without a device, while the production
/// implementation still uses the exact same plugin (there is no second GPS
/// publisher).
abstract class LocationPlatform {
  Future<bool> isLocationServiceEnabled();

  Future<LocationPermission> checkPermission();

  Future<LocationPermission> requestPermission();

  Stream<Position> getPositionStream({
    required LocationSettings locationSettings,
  });

  Future<bool> openAppSettings();

  Future<bool> openLocationSettings();
}

/// Production implementation backed by the Geolocator plugin.
class GeolocatorLocationPlatform implements LocationPlatform {
  const GeolocatorLocationPlatform();

  @override
  Future<bool> isLocationServiceEnabled() {
    return Geolocator.isLocationServiceEnabled();
  }

  @override
  Future<LocationPermission> checkPermission() {
    return Geolocator.checkPermission();
  }

  @override
  Future<LocationPermission> requestPermission() {
    return Geolocator.requestPermission();
  }

  @override
  Stream<Position> getPositionStream({
    required LocationSettings locationSettings,
  }) {
    return Geolocator.getPositionStream(locationSettings: locationSettings);
  }

  @override
  Future<bool> openAppSettings() {
    return Geolocator.openAppSettings();
  }

  @override
  Future<bool> openLocationSettings() {
    return Geolocator.openLocationSettings();
  }
}
