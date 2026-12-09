import 'package:flutter_test/flutter_test.dart';

import 'package:dispatch_tracking/core/constants/app_constants.dart';
import 'package:dispatch_tracking/core/utils/task_input_rules.dart';
import 'package:dispatch_tracking/features/tasks/data/task_repository.dart';

void main() {
  group('Task type options', () {
    test('use the approved labels and never expose the legacy alias', () {
      expect(AppConstants.taskTypes, [
        'Pengiriman',
        'Pengambilan',
        'Antar-Jemput',
      ]);
      expect(AppConstants.taskTypes, isNot(contains('Penjemputan')));
      expect(AppConstants.itemSizes, ['Kecil', 'Sedang', 'Besar']);
    });
  });

  group('Item name and plate validation', () {
    test('item name is required and whitespace does not count', () {
      expect(TaskInputRules.validateItemName(null), isNotNull);
      expect(TaskInputRules.validateItemName('   '), isNotNull);
      expect(TaskInputRules.validateItemName('Paket Dokumen'), isNull);
    });

    test('plate is required and normalized with trim + uppercase', () {
      expect(TaskInputRules.validatePlate(null), isNotNull);
      expect(TaskInputRules.validatePlate('   '), isNotNull);
      expect(TaskInputRules.validatePlate('b 1234 xyz'), isNull);

      expect(TaskInputRules.normalizePlate(' b 1234 xyz '), 'B 1234 XYZ');
      expect(TaskInputRules.normalizePlate('B 1234 XYZ'), 'B 1234 XYZ');
    });
  });

  group('Dimension validation', () {
    test('all empty is allowed', () {
      const values = ['', '  ', ''];
      expect(TaskInputRules.hasAnyDimension(values), isFalse);
      expect(TaskInputRules.validateDimension('', anyDimension: false), isNull);
    });

    test('entering any dimension makes all three mandatory', () {
      expect(TaskInputRules.hasAnyDimension(['30', '', '']), isTrue);
      expect(TaskInputRules.hasAnyDimension(['', '  ', '10']), isTrue);
      expect(
        TaskInputRules.validateDimension('', anyDimension: true),
        'Wajib diisi.',
      );
      expect(
        TaskInputRules.validateDimension('  ', anyDimension: true),
        'Wajib diisi.',
      );
    });

    test('dimensions must be positive finite numbers', () {
      for (final raw in ['0', '-1', 'abc', 'NaN', 'Infinity']) {
        expect(
          TaskInputRules.validateDimension(raw, anyDimension: true),
          'Harus > 0.',
          reason: raw,
        );
      }
      expect(
        TaskInputRules.validateDimension('30', anyDimension: true),
        isNull,
      );
    });

    test('accepts both dot and comma decimals', () {
      expect(TaskInputRules.parseDimensionCm('30'), 30.0);
      expect(TaskInputRules.parseDimensionCm('20.5'), 20.5);
      expect(TaskInputRules.parseDimensionCm(' 12,5 '), 12.5);
      expect(TaskInputRules.parseDimensionCm(''), isNull);
      expect(TaskInputRules.parseDimensionCm('abc'), isNull);
    });
  });

  group('create_task_atomic_v2 payload', () {
    test('uses the exact RPC parameter names and normalizes user input', () {
      final params = TaskRepository.buildCreateTaskParams(
        taskType: ' Pengiriman ',
        itemName: '  Paket Dokumen  ',
        vehicleRequired: ' Motor ',
        itemSize: ' Kecil ',
        pickupLocation: ' Kantor A ',
        destinationLocation: ' Kantor B ',
        licensePlate: ' b 1234 xyz ',
        assignedDriverId: 'driver-1',
        itemLengthCm: 30,
        itemWidthCm: 20.5,
        itemHeightCm: 10,
      );

      expect(params.keys.toSet(), {
        'p_task_type',
        'p_item_name',
        'p_vehicle_required',
        'p_item_size',
        'p_pickup_location',
        'p_destination_location',
        'p_license_plate',
        'p_assigned_driver_id',
        'p_item_length_cm',
        'p_item_width_cm',
        'p_item_height_cm',
      });
      expect(params['p_task_type'], 'Pengiriman');
      expect(params['p_item_name'], 'Paket Dokumen');
      expect(params['p_vehicle_required'], 'Motor');
      expect(params['p_item_size'], 'Kecil');
      expect(params['p_pickup_location'], 'Kantor A');
      expect(params['p_destination_location'], 'Kantor B');
      expect(params['p_license_plate'], 'B 1234 XYZ');
      expect(params['p_assigned_driver_id'], 'driver-1');
      expect(params['p_item_length_cm'], 30);
      expect(params['p_item_width_cm'], 20.5);
      expect(params['p_item_height_cm'], 10);
    });

    test('keeps optional dimensions and driver assignment nullable', () {
      final params = TaskRepository.buildCreateTaskParams(
        taskType: 'Pengambilan',
        itemName: 'Dokumen',
        vehicleRequired: 'Motor',
        itemSize: 'Kecil',
        pickupLocation: 'A',
        destinationLocation: 'B',
        licensePlate: 'B 1 XYZ',
        assignedDriverId: null,
      );

      expect(params['p_assigned_driver_id'], isNull);
      expect(params['p_item_length_cm'], isNull);
      expect(params['p_item_width_cm'], isNull);
      expect(params['p_item_height_cm'], isNull);
    });
  });
}
