import 'package:flutter_test/flutter_test.dart';

import 'package:dispatch_tracking/features/drivers/domain/driver_model.dart';
import 'package:dispatch_tracking/features/tracking/domain/driver_location_model.dart';
import 'package:dispatch_tracking/features/tracking/domain/location_freshness.dart';
import 'package:dispatch_tracking/features/tracking/domain/tracking_marker.dart';

DriverLocation _location(double lat, double lng, DateTime updatedAt) {
  return DriverLocation(latitude: lat, longitude: lng, updatedAt: updatedAt);
}

void main() {
  final now = DateTime(2026, 1, 1, 10, 0, 30);
  const policy = LocationFreshnessPolicy(freshWindow: Duration(seconds: 30));

  group('LocationFreshnessPolicy', () {
    test('a location inside the window is fresh', () {
      expect(
        policy.stateFor(now.subtract(const Duration(seconds: 10)), now: now),
        LocationFreshness.fresh,
      );
      expect(
        policy.stateFor(now.subtract(const Duration(seconds: 30)), now: now),
        LocationFreshness.fresh,
      );
    });

    test('a location beyond the window is stale', () {
      expect(
        policy.stateFor(now.subtract(const Duration(seconds: 31)), now: now),
        LocationFreshness.stale,
      );
      expect(
        policy.stateFor(now.subtract(const Duration(minutes: 3)), now: now),
        LocationFreshness.stale,
      );
    });

    test('a future timestamp caused by clock skew is not called stale', () {
      expect(
        policy.stateFor(now.add(const Duration(minutes: 1)), now: now),
        LocationFreshness.fresh,
      );
    });

    test('the window is configurable', () {
      const short = LocationFreshnessPolicy(freshWindow: Duration(seconds: 5));
      expect(
        short.stateFor(now.subtract(const Duration(seconds: 10)), now: now),
        LocationFreshness.stale,
      );
    });

    test('age labels use the stored server timestamp', () {
      expect(
        LocationFreshnessPolicy.describeAge(
          now.subtract(const Duration(seconds: 10)),
          now: now,
        ),
        'baru saja',
      );
      expect(
        LocationFreshnessPolicy.describeAge(
          now.subtract(const Duration(minutes: 2)),
          now: now,
        ),
        '2 mnt lalu',
      );
      expect(
        LocationFreshnessPolicy.describeAge(
          now.subtract(const Duration(hours: 3)),
          now: now,
        ),
        '3 jam lalu',
      );
    });
  });

  group('marker freshness', () {
    Driver driver() {
      return Driver(
        id: 'driver-1',
        vehicleType: 'Motor',
        licensePlate: '',
        isOnline: true,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        name: 'Budi',
      );
    }

    test('builds stale markers from the stored timestamp', () {
      final markers = buildTrackingMarkers(
        locations: {
          'fresh': _location(
            -6.2,
            106.8,
            now.subtract(const Duration(seconds: 5)),
          ),
          'stale': _location(
            -6.3,
            106.9,
            now.subtract(const Duration(minutes: 1)),
          ),
        },
        driversById: {'fresh': driver(), 'stale': driver()},
        freshnessPolicy: policy,
        now: now,
      );

      expect(markers['fresh']!.isFresh, isTrue);
      expect(markers['stale']!.isFresh, isFalse);
    });

    test('a freshness transition updates the marker once', () {
      final previous = <String, TrackingMarker>{
        'driver': TrackingMarker(
          driverId: 'driver',
          latitude: -6.2,
          longitude: 106.8,
          vehicleKey: 'motor',
          updatedAt: now,
          isFresh: true,
        ),
      };
      final next = <String, TrackingMarker>{
        'driver': TrackingMarker(
          driverId: 'driver',
          latitude: -6.2,
          longitude: 106.8,
          vehicleKey: 'motor',
          updatedAt: now,
          isFresh: false,
        ),
      };

      final diff = diffTrackingMarkers(previous, next);

      expect(diff.updated.keys, ['driver']);
    });
  });
}
