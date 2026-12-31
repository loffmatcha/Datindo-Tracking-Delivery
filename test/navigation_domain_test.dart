import 'package:flutter_test/flutter_test.dart';

import 'package:dispatch_tracking/core/geo/geo_math.dart';
import 'package:dispatch_tracking/core/geo/geo_point.dart';
import 'package:dispatch_tracking/features/navigation/domain/address_query.dart';
import 'package:dispatch_tracking/features/navigation/domain/navigation_formatters.dart';
import 'package:dispatch_tracking/features/navigation/domain/navigation_route.dart';
import 'package:dispatch_tracking/features/navigation/domain/route_profile.dart';

void main() {
  group('GeoPoint', () {
    test('accepts valid coordinates', () {
      expect(const GeoPoint(-6.2, 106.8).isValid, isTrue);
      expect(const GeoPoint(90, 180).isValid, isTrue);
      expect(const GeoPoint(-90, -180).isValid, isTrue);
    });

    test('rejects out-of-range and non-finite coordinates', () {
      expect(const GeoPoint(90.1, 0).isValid, isFalse);
      expect(const GeoPoint(0, 180.1).isValid, isFalse);
      expect(const GeoPoint(double.nan, 0).isValid, isFalse);
    });

    test('parses numeric and string coordinates', () {
      expect(GeoPoint.tryParse(-6.2, '106.8'), const GeoPoint(-6.2, 106.8));
      expect(GeoPoint.tryParse('abc', 106.8), isNull);
      expect(GeoPoint.tryParse(null, 106.8), isNull);
      expect(GeoPoint.tryParse(123.0, 106.8), isNull);
    });
  });

  group('distance', () {
    test('great-circle distance is zero for the same point', () {
      expect(
        distanceMeters(
          const GeoPoint(-6.2, 106.8),
          const GeoPoint(-6.2, 106.8),
        ),
        closeTo(0, 0.001),
      );
    });

    test('great-circle distance is roughly 111 km per degree of latitude', () {
      final distance = distanceMeters(
        const GeoPoint(-6.2, 106.8),
        const GeoPoint(-5.2, 106.8),
      );

      expect(distance, closeTo(111195, 500));
    });

    test('point on a polyline has near-zero deviation', () {
      final polyline = <GeoPoint>[
        const GeoPoint(-6.20, 106.80),
        const GeoPoint(-6.19, 106.80),
      ];

      expect(
        distanceToPolylineMeters(const GeoPoint(-6.195, 106.80), polyline),
        lessThan(0.5),
      );
    });

    test('point to the side reports a positive deviation', () {
      final polyline = <GeoPoint>[
        const GeoPoint(-6.20, 106.80),
        const GeoPoint(-6.19, 106.80),
      ];

      final deviation = distanceToPolylineMeters(
        const GeoPoint(-6.195, 106.81),
        polyline,
      );

      expect(deviation, greaterThan(1000));
      expect(deviation, lessThan(1200));
    });

    test('an empty polyline has infinite deviation', () {
      expect(
        distanceToPolylineMeters(const GeoPoint(-6.2, 106.8), const []),
        double.infinity,
      );
    });
  });

  group('normalizeAddress', () {
    test('trims and collapses whitespace', () {
      expect(
        normalizeAddress('  Jl.\tMerdeka \n  No. 1 '),
        'Jl. Merdeka No. 1',
      );
    });

    test('removes control characters', () {
      expect(normalizeAddress('Jl.\u0000 Merdeka'), 'Jl. Merdeka');
    });

    test('keeps an empty string empty', () {
      expect(normalizeAddress('   '), '');
    });
  });

  group('RouteProfile.forVehicle', () {
    test('maps known vehicle labels', () {
      expect(RouteProfile.forVehicle('Motor'), RouteProfile.motorcycle);
      expect(RouteProfile.forVehicle('mobil'), RouteProfile.car);
      expect(RouteProfile.forVehicle('Van'), RouteProfile.lightTruck);
      expect(RouteProfile.forVehicle('Truk'), RouteProfile.truck);
      expect(RouteProfile.forVehicle(' Truck '), RouteProfile.truck);
    });

    test('falls back to a passenger car for unknown or missing labels', () {
      expect(RouteProfile.forVehicle(null), RouteProfile.car);
      expect(RouteProfile.forVehicle('Kapal'), RouteProfile.car);
      expect(RouteProfile.forVehicle(''), RouteProfile.car);
    });

    test('API values stay inside the documented mode list', () {
      const documented = {'motorcycle', 'drive', 'light_truck', 'truck'};

      for (final profile in RouteProfile.values) {
        expect(documented, contains(profile.apiValue));
      }
    });
  });

  group('navigation formatters', () {
    test('formats meters and kilometers in Indonesian style', () {
      expect(formatDistance(0), '0 m');
      expect(formatDistance(999.4), '999 m');
      expect(formatDistance(1000), '1,0 km');
      expect(formatDistance(1540), '1,5 km');
      expect(formatDistance(15400), '15 km');
      expect(formatDistance(-1), '-');
      expect(formatDistance(double.infinity), '-');
    });

    test('formats durations compactly', () {
      expect(formatDuration(Duration.zero), '-');
      expect(formatDuration(const Duration(seconds: 45)), '45 dtk');
      expect(formatDuration(const Duration(minutes: 1)), '1 mnt');
      expect(formatDuration(const Duration(minutes: 75)), '1 j 15 mnt');
      expect(formatDuration(const Duration(hours: 2)), '2 j');
    });

    test('formats arrival clock with a zero-padded hour', () {
      final now = DateTime(2026, 12, 13, 8, 45);

      expect(formatClock(now), '08.45');
      expect(formatEtaClock(now, const Duration(minutes: 20)), '09.05');
      expect(formatEtaClock(now, Duration.zero), '-');
    });
  });

  group('NavigationRoute', () {
    test('serializes to a GeoJSON LineString with lon/lat order', () {
      final route = NavigationRoute(
        points: const [GeoPoint(-6.2, 106.8), GeoPoint(-6.21, 106.81)],
        distanceMeters: 1500,
        duration: const Duration(minutes: 5),
        profile: RouteProfile.motorcycle,
        calculatedAt: DateTime(2026, 12, 13),
      );

      final json = route.toGeoJson();
      final feature = (json['features'] as List).first as Map;
      final geometry = feature['geometry'] as Map;

      expect(json['type'], 'FeatureCollection');
      expect(geometry['type'], 'LineString');
      expect(geometry['coordinates'], [
        [106.8, -6.2],
        [106.81, -6.21],
      ]);
      expect((feature['properties'] as Map)['profile'], 'motorcycle');
    });

    test('requires at least two points to be valid', () {
      final singlePoint = NavigationRoute(
        points: const [GeoPoint(-6.2, 106.8)],
        distanceMeters: 10,
        duration: const Duration(seconds: 5),
        profile: RouteProfile.car,
        calculatedAt: DateTime(2026, 12, 13),
      );

      expect(singlePoint.isValid, isFalse);
    });
  });
}
