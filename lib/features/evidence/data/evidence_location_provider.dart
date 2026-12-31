import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import 'package:dispatch_tracking/features/evidence/domain/evidence_models.dart';

/// One-shot location reader used to stamp evidence capture metadata.
///
/// This is deliberately NOT a stream and NOT a publisher: Phase 3.1's
/// `LocationService` remains the only continuous driver location publisher.
abstract class EvidenceLocationProvider {
  Future<GpsFix?> currentFix();
}

/// Production implementation backed by Geolocator.
///
/// Returns null when location is disabled or permission is missing. It never
/// prompts here: evidence capture must not be blocked by location, and the
/// watermark must be able to say "GPS tidak tersedia" honestly.
class GeolocatorEvidenceLocationProvider implements EvidenceLocationProvider {
  const GeolocatorEvidenceLocationProvider();

  @override
  Future<GpsFix?> currentFix() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return null;
      final permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever ||
          permission == LocationPermission.unableToDetermine) {
        return null;
      }

      final position = await Geolocator.getCurrentPosition(
        locationSettings: _locationSettings(),
      );
      if (position.isMocked) return null;

      final fix = GpsFix(
        latitude: position.latitude,
        longitude: position.longitude,
        accuracyMeters: position.accuracy > 0 ? position.accuracy : null,
        timestamp: position.timestamp,
        isUploadTime: false,
      );
      return fix.isValid ? fix : null;
    } catch (_) {
      return null;
    }
  }

  LocationSettings _locationSettings() {
    if (defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: 0,
        forceLocationManager: false,
        timeLimit: const Duration(seconds: 8),
      );
    }
    return const LocationSettings(
      accuracy: LocationAccuracy.high,
      timeLimit: Duration(seconds: 8),
    );
  }
}
