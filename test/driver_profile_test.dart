import 'package:flutter_test/flutter_test.dart';

import 'package:dispatch_tracking/features/auth/data/auth_repository.dart';
import 'package:dispatch_tracking/features/drivers/domain/driver_model.dart';

Driver _driver({String licensePlate = ''}) {
  return Driver(
    id: 'driver-1',
    vehicleType: 'Motor',
    licensePlate: licensePlate,
    isOnline: false,
    createdAt: DateTime(2026, 1, 1),
    updatedAt: DateTime(2026, 1, 1),
    name: 'Budi',
    phone: '0812',
  );
}

void main() {
  group('Legacy driver plate', () {
    test('a null database plate loads as an empty string', () {
      final driver = Driver.fromJson({
        'id': 'driver-1',
        'vehicle_type': 'Motor',
        'license_plate': null,
        'is_online': false,
        'created_at': '2026-01-01T00:00:00Z',
        'updated_at': '2026-01-01T00:00:00Z',
        'users': {'name': 'Budi', 'phone': '0812'},
      });

      expect(driver.licensePlate, '');
      expect(driver.name, 'Budi');
    });

    test('an empty plate is written as NULL, never as an empty string', () {
      expect(_driver().toJson()['license_plate'], isNull);
      expect(_driver(licensePlate: '   ').toJson()['license_plate'], isNull);
      expect(
        _driver(licensePlate: 'b 1234 xyz').toJson()['license_plate'],
        'b 1234 xyz',
      );
    });

    test('the profile payload no longer writes a plate', () {
      expect(_driver().toJson().containsKey('license_plate'), isTrue);
      // Legacy rows keep the column, but new driver accounts must not set it.
      final payload = AuthRepository.buildDriverAccountPayload(
        email: 'driver@example.com',
        password: 'secret123',
        name: ' Budi ',
        phone: ' 0812 ',
        vehicleType: 'Motor',
      );

      expect(payload.keys.toSet(), {
        'email',
        'password',
        'name',
        'phone',
        'vehicleType',
      });
      expect(payload.containsKey('licensePlate'), isFalse);
      expect(payload['name'], 'Budi');
      expect(payload['phone'], '0812');
    });
  });

  group('Driver vehicle icon data', () {
    test('vehicle type is preserved for the shared icon mapping', () {
      expect(_driver().toJson()['vehicle_type'], 'Motor');
    });
  });
}
