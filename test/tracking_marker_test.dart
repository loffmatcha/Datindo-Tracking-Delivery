import 'package:flutter_test/flutter_test.dart';

import 'package:dispatch_tracking/core/utils/vehicle_icons.dart';
import 'package:dispatch_tracking/features/drivers/domain/driver_model.dart';
import 'package:dispatch_tracking/features/tracking/domain/driver_location_model.dart';
import 'package:dispatch_tracking/features/tracking/domain/tracking_marker.dart';
import 'package:dispatch_tracking/features/tracking/presentation/vehicle_marker_icon.dart';

Driver _driver(String id, String vehicleType) {
  return Driver(
    id: id,
    vehicleType: vehicleType,
    licensePlate: '',
    isOnline: true,
    createdAt: DateTime(2026, 1, 1),
    updatedAt: DateTime(2026, 1, 1),
    name: 'Driver $id',
  );
}

DriverLocation _location(double lat, double lng, {DateTime? updatedAt}) {
  return DriverLocation(
    latitude: lat,
    longitude: lng,
    updatedAt: updatedAt ?? DateTime(2026, 1, 1, 10),
  );
}

void main() {
  group('tracking marker mapping', () {
    test('keeps driver identity, coordinates and timestamp', () {
      final updatedAt = DateTime(2026, 2, 3, 4, 5, 6);
      final markers = buildTrackingMarkers(
        locations: {'driver-1': _location(-6.2, 106.8, updatedAt: updatedAt)},
        driversById: {'driver-1': _driver('driver-1', 'Motor')},
      );

      final marker = markers['driver-1']!;
      expect(marker.driverId, 'driver-1');
      expect(marker.latitude, -6.2);
      expect(marker.longitude, 106.8);
      expect(marker.updatedAt, updatedAt);
      expect(marker.vehicleKey, 'motor');
    });

    test('uses the shared case-insensitive vehicle mapping', () {
      final markers = buildTrackingMarkers(
        locations: {
          'a': _location(1, 1),
          'b': _location(2, 2),
          'c': _location(3, 3),
          'd': _location(4, 4),
        },
        driversById: {
          'a': _driver('a', ' motor '),
          'b': _driver('b', 'MOBIL'),
          'c': _driver('c', 'Van'),
          'd': _driver('d', 'Truk'),
        },
      );

      expect(markers['a']!.vehicleKey, vehicleKeyFor('Motor'));
      expect(markers['b']!.vehicleKey, vehicleKeyFor('Mobil'));
      expect(markers['c']!.vehicleKey, 'van');
      expect(markers['d']!.vehicleKey, 'truk');
    });

    test('unknown or missing vehicle type falls back safely', () {
      final markers = buildTrackingMarkers(
        locations: {'unknown': _location(1, 1), 'missing': _location(2, 2)},
        driversById: {'unknown': _driver('unknown', 'Pesawat')},
      );

      expect(markers['unknown']!.vehicleKey, 'fallback');
      expect(markers['missing']!.vehicleKey, 'fallback');
      expect(vehicleIconFor('Pesawat'), vehicleIconFor(null));
    });

    test('divider classes map to stable MapLibre image names', () {
      expect(
        VehicleMarkerIcon.imageNameForType('Motor'),
        'vehicle-marker-motor',
      );
      expect(
        VehicleMarkerIcon.imageNameForType('MOBIL'),
        'vehicle-marker-mobil',
      );
      expect(
        VehicleMarkerIcon.imageNameForType('Tidak Dikenal'),
        'vehicle-marker-fallback',
      );
      expect(
        VehicleMarkerIcon.imageNameForType(null),
        VehicleMarkerIcon.imageNameForType('Tidak Dikenal'),
      );
    });
  });

  group('tracking marker diff', () {
    test('detects added, moved and removed drivers', () {
      final previous = {
        'moved': TrackingMarker(
          driverId: 'moved',
          latitude: 1,
          longitude: 1,
          vehicleKey: 'motor',
          updatedAt: DateTime(2026),
        ),
        'removed': TrackingMarker(
          driverId: 'removed',
          latitude: 2,
          longitude: 2,
          vehicleKey: 'mobil',
          updatedAt: DateTime(2026),
        ),
        'unchanged': TrackingMarker(
          driverId: 'unchanged',
          latitude: 3,
          longitude: 3,
          vehicleKey: 'van',
          updatedAt: DateTime(2026),
        ),
      };
      final next = {
        'moved': TrackingMarker(
          driverId: 'moved',
          latitude: 1.5,
          longitude: 1.5,
          vehicleKey: 'motor',
          updatedAt: DateTime(2026),
        ),
        'unchanged': TrackingMarker(
          driverId: 'unchanged',
          latitude: 3,
          longitude: 3,
          vehicleKey: 'van',
          updatedAt: DateTime(2026),
        ),
        'added': TrackingMarker(
          driverId: 'added',
          latitude: 4,
          longitude: 4,
          vehicleKey: 'truk',
          updatedAt: DateTime(2026),
        ),
      };

      final diff = diffTrackingMarkers(previous, next);

      expect(diff.added.keys, ['added']);
      expect(diff.updated.keys, ['moved']);
      expect(diff.removed, ['removed']);
    });

    test('a timestamp-only change does not rebuild the map symbol', () {
      final previous = {
        'driver': TrackingMarker(
          driverId: 'driver',
          latitude: 1,
          longitude: 1,
          vehicleKey: 'motor',
          updatedAt: DateTime(2026, 1, 1),
        ),
      };
      final next = {
        'driver': TrackingMarker(
          driverId: 'driver',
          latitude: 1,
          longitude: 1,
          vehicleKey: 'motor',
          updatedAt: DateTime(2026, 1, 2),
        ),
      };

      final diff = diffTrackingMarkers(previous, next);

      expect(diff.added, isEmpty);
      expect(diff.updated, isEmpty);
      expect(diff.removed, isEmpty);
    });
  });
}
