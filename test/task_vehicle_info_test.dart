import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dispatch_tracking/core/constants/app_constants.dart';
import 'package:dispatch_tracking/core/utils/vehicle_icons.dart';
import 'package:dispatch_tracking/features/tasks/domain/task_model.dart';

Task _task(Map<String, dynamic> overrides) {
  return Task.fromJson({
    'id': 'task-1',
    'admin_id': 'admin-1',
    'task_type': 'Pengiriman',
    'vehicle_required': 'Motor',
    'item_size': 'Kecil',
    'pickup_location': 'A',
    'destination_location': 'B',
    'status': 'PENDING',
    'created_at': '2026-01-01T00:00:00Z',
    'updated_at': '2026-01-01T00:00:00Z',
    ...overrides,
  });
}

void main() {
  test('legacy task_type Penjemputan displays as Pengambilan', () {
    expect(AppConstants.displayTaskType('Penjemputan'), 'Pengambilan');
    expect(AppConstants.displayTaskType(' Pengiriman '), 'Pengiriman');

    final legacy = _task({'task_type': 'Penjemputan'});
    expect(legacy.displayTaskType, 'Pengambilan');
    expect(legacy.displayTitle, 'Pengambilan');
  });

  test('legacy rows without the new columns still load safely', () {
    final legacy = _task({});

    expect(legacy.itemName, isNull);
    expect(legacy.licensePlate, isNull);
    expect(legacy.itemLengthCm, isNull);
    expect(legacy.formattedDimensions, isNull);
    expect(legacy.displayLicensePlate, '-');
    expect(legacy.displayTitle, 'Pengiriman');
  });

  test('new task fields parse and render', () {
    final task = _task({
      'task_type': 'Pengambilan',
      'item_name': '  Paket Dokumen  ',
      'license_plate': ' b 1234 xyz ',
      'item_length_cm': 30,
      'item_width_cm': 20.5,
      'item_height_cm': 10,
    });

    expect(task.displayTitle, 'Paket Dokumen');
    expect(task.displayTaskType, 'Pengambilan');
    expect(task.displayLicensePlate, 'b 1234 xyz');
    expect(task.formattedDimensions, '30 × 20.5 × 10 cm');
  });

  test(
    'vehicle icons are centralized, case-insensitive, and have a fallback',
    () {
      expect(vehicleIconFor('Motor'), Icons.two_wheeler);
      expect(vehicleIconFor('mobil'), Icons.directions_car);
      expect(vehicleIconFor('VAN'), Icons.airport_shuttle);
      expect(vehicleIconFor('Truk'), Icons.local_shipping);
      expect(vehicleIconFor('Tidak Dikenal'), Icons.directions_car);
      expect(vehicleIconFor(null), Icons.directions_car);
    },
  );
}
