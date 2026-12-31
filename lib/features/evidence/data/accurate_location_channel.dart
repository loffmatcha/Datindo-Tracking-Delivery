import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:dispatch_tracking/features/evidence/domain/evidence_models.dart';

/// Android one-shot location backed by Google Play Services fused provider.
///
/// Allows an accuracy target and a wait budget: the native side only resolves
/// early once a fresh fix with `accuracy <= targetAccuracyMeters` arrives, and
/// otherwise returns the best fresh fix seen before [maxWait] expires (or
/// null when no fix was received). Returns null on non-Android platforms or
/// when the channel is unavailable, so callers can fall back to geolocator.
class AccurateLocationChannel {
  AccurateLocationChannel._();

  static const MethodChannel _channel = MethodChannel(
    'com.bening.tracking/accurate_location',
  );

  static Future<GpsFix?> currentFix({
    required double targetAccuracyMeters,
    required Duration maxWait,
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return null;
    }

    try {
      final raw = await _channel
          .invokeMapMethod<String, dynamic>('getCurrentLocation', {
            'targetAccuracyMeters': targetAccuracyMeters,
            'maxWaitMillis': maxWait.inMilliseconds,
          });
      if (raw == null) return null;
      if (raw['isMock'] == true) return null;

      final latitude = (raw['latitude'] as num?)?.toDouble();
      final longitude = (raw['longitude'] as num?)?.toDouble();
      if (latitude == null || longitude == null) return null;

      final timestampMillis = (raw['timestamp'] as num?)?.toInt();
      final fix = GpsFix(
        latitude: latitude,
        longitude: longitude,
        accuracyMeters: (raw['accuracy'] as num?)?.toDouble(),
        timestamp: timestampMillis == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(timestampMillis),
      );
      return fix.isValid ? fix : null;
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }
}
