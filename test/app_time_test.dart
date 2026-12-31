import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

import 'package:dispatch_tracking/core/utils/app_time.dart';

DateTime _utc() => DateTime.utc(2026, 1, 1, 23, 30);

void main() {
  group('AppTime timezone policy', () {
    test('UTC instants are displayed in device-local time', () {
      final utc = _utc();
      expect(utc.isUtc, isTrue);
      expect(AppTime.toLocal(utc).isUtc, isFalse);
      expect(
        AppTime.format(utc, 'yyyy-MM-dd HH:mm'),
        DateFormat('yyyy-MM-dd HH:mm').format(utc.toLocal()),
      );
    });

    test('local values are not double-converted', () {
      final local = DateTime(2026, 1, 1, 10, 30);
      expect(AppTime.toLocal(local).isUtc, isFalse);
      expect(
        AppTime.format(local, 'yyyy-MM-dd HH:mm:ss'),
        DateFormat('yyyy-MM-dd HH:mm:ss').format(local),
      );

      final once = AppTime.toLocal(_utc());
      final twice = AppTime.toLocal(once);
      expect(twice.isUtc, isFalse);
      expect(
        twice.millisecondsSinceEpoch,
        once.millisecondsSinceEpoch,
        reason: 'toLocal must be idempotent',
      );
    });

    test('a UTC midnight boundary uses the local calendar date', () {
      final utc = _utc();
      final local = utc.toLocal();
      expect(
        AppTime.format(utc, 'yyyy-MM-dd HH:mm'),
        '${DateFormat('yyyy-MM-dd').format(local)} '
        '${DateFormat('HH:mm').format(local)}',
      );
    });

    test('client timestamps serialize as UTC instants', () {
      final local = DateTime(2026, 1, 1, 10, 30);
      final iso = AppTime.toUtcIso(local);

      expect(iso.endsWith('Z'), isTrue);
      expect(DateTime.parse(iso).isUtc, isTrue);
      expect(DateTime.parse(iso).isAtSameMomentAs(local), isTrue);
      expect(AppTime.nowUtcIso().endsWith('Z'), isTrue);
    });

    test('sorting still compares actual instants', () {
      final earlierUtc = DateTime.utc(2026, 1, 1, 1);
      final middleLocal = DateTime(2026, 1, 1, 4);
      final laterUtc = DateTime.utc(2026, 1, 1, 20);

      final sorted = [laterUtc, middleLocal, earlierUtc]..sort();
      final epochs = sorted
          .map((value) => value.millisecondsSinceEpoch)
          .toList();

      expect(epochs, equals([...epochs]..sort()));
    });
  });

  group('Audited paths use the policy', () {
    test('Supabase timestamptz writes are serialized as UTC', () {
      final tracking = File(
        'lib/features/tracking/data/tracking_repository.dart',
      ).readAsStringSync();
      final drivers = File('lib/features/drivers/data/driver_repository.dart')
          .readAsStringSync();

      expect(tracking, contains('AppTime.nowUtcIso()'));
      expect(tracking, isNot(contains('DateTime.now().toIso8601String()')));
      expect(drivers, contains('AppTime.nowUtcIso()'));
      expect(drivers, isNot(contains('DateTime.now().toIso8601String()')));
    });

    test('model serializers force UTC', () {
      for (final path in const [
        'lib/features/tasks/domain/task_model.dart',
        'lib/features/history/domain/task_history_model.dart',
        'lib/features/tracking/domain/driver_location_model.dart',
        'lib/features/drivers/domain/driver_model.dart',
        'lib/features/auth/domain/user_model.dart',
      ]) {
        final source = File(path).readAsStringSync();
        expect(source, contains('AppTime.toUtcIso('), reason: path);
      }
    });

    test(
      'display sites use AppTime and the watermark converts GPS fix time',
      () {
        for (final path in const [
          'lib/features/tasks/presentation/task_detail_screen.dart',
          'lib/features/tasks/presentation/admin_task_list_screen.dart',
          'lib/features/auth/presentation/driver_dashboard_screen.dart',
          'lib/features/history/presentation/history_screen.dart',
          'lib/features/tracking/presentation/admin_tracking_screen.dart',
        ]) {
          final source = File(path).readAsStringSync();
          expect(source, contains('AppTime.format('), reason: path);
          expect(source, isNot(contains('DateFormat(')), reason: path);
        }

        final watermark = File(
          'lib/features/evidence/domain/evidence_watermark.dart',
        ).readAsStringSync();
        expect(watermark, contains('AppTime.format(captureGps.timestamp!'));
        expect(watermark, isNot(contains('DateFormat(')));
      },
    );

    test('no hardcoded timezone offsets exist in the application', () {
      final files = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.dart'))
          .toList();

      for (final file in files) {
        final source = file.readAsStringSync();
        expect(
          source,
          isNot(contains('Duration(hours: 7)')),
          reason: file.path,
        );
        expect(source, isNot(contains('UTC+7')), reason: file.path);
        expect(source, isNot(contains('WIB')), reason: file.path);
        expect(
          source,
          isNot(contains('add(Duration(hours: 7))')),
          reason: file.path,
        );
      }
    });
  });
}
