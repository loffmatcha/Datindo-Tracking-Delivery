import 'package:flutter_test/flutter_test.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:dispatch_tracking/core/constants/enums.dart';
import 'package:dispatch_tracking/features/navigation/domain/external_navigation.dart';
import 'package:dispatch_tracking/features/tasks/domain/task_model.dart';

Task _task({
  TaskStatus status = TaskStatus.ON_THE_WAY,
  String pickup = 'Jl. Pengambilan No. 1, Jakarta',
  String destination = 'Jl. Tujuan No. 2, Bandung',
  String vehicle = 'Motor',
}) {
  return Task(
    taskId: 'task-1',
    adminId: 'admin-1',
    assignedDriverId: 'driver-1',
    taskType: 'Pengiriman',
    vehicleRequired: vehicle,
    itemSize: 'Kecil',
    pickupLocation: pickup,
    destinationLocation: destination,
    status: status,
    createdAt: DateTime(2026, 1, 1),
    updatedAt: DateTime(2026, 1, 1),
  );
}

class _RecordingLauncher {
  _RecordingLauncher(this.results);

  final List<bool> results;
  final List<({Uri uri, LaunchMode mode})> calls = [];

  Future<bool> call(Uri uri, LaunchMode mode) async {
    calls.add((uri: uri, mode: mode));
    return results.isEmpty ? false : results.removeAt(0);
  }
}

void main() {
  group('Vehicle travel mode', () {
    test('motorcycles use two-wheeler', () {
      expect(
        externalNavigationModeForVehicle('Motor'),
        ExternalNavigationMode.twoWheeler,
      );
      expect(
        externalNavigationModeForVehicle('  motor '),
        ExternalNavigationMode.twoWheeler,
      );
      expect(
        externalNavigationModeForVehicle('Sepeda Motor'),
        ExternalNavigationMode.twoWheeler,
      );
    });

    test('cars, vans and trucks use driving', () {
      for (final vehicle in const ['Mobil', 'Van', 'Truk', '', 'Unknown']) {
        expect(
          externalNavigationModeForVehicle(vehicle),
          ExternalNavigationMode.driving,
          reason: vehicle,
        );
      }
    });
  });

  group('Target rules', () {
    test('PICKED_UP defaults to destination', () {
      expect(
        externalNavigationTargetFor(TaskStatus.PICKED_UP),
        ExternalNavigationTarget.destination,
      );
    });

    test('ACCEPTED/ON_THE_WAY retain pickup as the default', () {
      expect(
        externalNavigationTargetFor(TaskStatus.ACCEPTED),
        ExternalNavigationTarget.pickup,
      );
      expect(
        externalNavigationTargetFor(TaskStatus.ON_THE_WAY),
        ExternalNavigationTarget.pickup,
      );
    });

    test('eligibility matches the existing task rules', () {
      expect(isExternalNavigationEligible(TaskStatus.ACCEPTED), isTrue);
      expect(isExternalNavigationEligible(TaskStatus.ON_THE_WAY), isTrue);
      expect(isExternalNavigationEligible(TaskStatus.PICKED_UP), isTrue);
      expect(isExternalNavigationEligible(TaskStatus.PENDING), isFalse);
      expect(isExternalNavigationEligible(TaskStatus.COMPLETED), isFalse);
    });
  });

  group('Destination selection', () {
    test('uses the exact selected task address', () {
      final task = _task();
      expect(
        externalNavigationAddressFor(task, ExternalNavigationTarget.pickup),
        'Jl. Pengambilan No. 1, Jakarta',
      );
      expect(
        externalNavigationAddressFor(
          task,
          ExternalNavigationTarget.destination,
        ),
        'Jl. Tujuan No. 2, Bandung',
      );
    });

    test('an empty selected address is never replaced by the other one', () {
      final task = _task(pickup: '   ');
      expect(
        externalNavigationAddressFor(task, ExternalNavigationTarget.pickup),
        isNull,
      );
      expect(
        externalNavigationAddressFor(
          task,
          ExternalNavigationTarget.destination,
        ),
        isNotNull,
      );
    });
  });

  group('Google Maps URL', () {
    test('is official, encoded and key-free', () {
      final url = buildGoogleMapsDirectionsUrl(
        destinationQuery: 'Jl. A & B #1, 100%',
        mode: ExternalNavigationMode.twoWheeler,
      );
      final uri = Uri.parse(url);

      expect(uri.scheme, 'https');
      expect(uri.host, 'www.google.com');
      expect(uri.path, '/maps/dir/');
      expect(uri.queryParameters['api'], '1');
      expect(uri.queryParameters['destination'], 'Jl. A & B #1, 100%');
      expect(uri.queryParameters['travelmode'], 'two-wheeler');
      expect(url.toLowerCase(), isNot(contains('apikey')));
      expect(url.toLowerCase(), isNot(contains('api_key')));
      expect(url.toLowerCase(), isNot(contains('key=')));
      expect(url, isNot(contains('AIza')));
    });

    test('driving mode is selected for cars', () {
      final uri = Uri.parse(
        buildGoogleMapsDirectionsUrl(
          destinationQuery: 'Jl. Tujuan',
          mode: ExternalNavigationMode.driving,
        ),
      );
      expect(uri.queryParameters['travelmode'], 'driving');
    });

    test('empty destinations are rejected', () {
      expect(
        () => buildGoogleMapsDirectionsUrl(
          destinationQuery: '  ',
          mode: ExternalNavigationMode.driving,
        ),
        throwsArgumentError,
      );
    });
  });

  group('Validated coordinates', () {
    test('a valid coordinate pair is preferred over the address', () {
      final launcher = ExternalNavigationLauncher(
        launch: (uri, mode) async => true,
      );
      final uri = launcher.uriFor(
        task: _task(vehicle: 'Mobil'),
        target: ExternalNavigationTarget.destination,
        validatedDestinationCoordinates: '-6.200000,106.800000',
      );

      expect(uri, isNotNull);
      expect(uri!.queryParameters['destination'], '-6.200000,106.800000');
      expect(uri.queryParameters['travelmode'], 'driving');
    });

    test('invalid coordinates fall back to the task address', () {
      final launcher = ExternalNavigationLauncher(
        launch: (uri, mode) async => true,
      );
      final uri = launcher.uriFor(
        task: _task(),
        target: ExternalNavigationTarget.pickup,
        validatedDestinationCoordinates: 'not-a-coordinate',
      );

      expect(
        uri!.queryParameters['destination'],
        'Jl. Pengambilan No. 1, Jakarta',
      );
    });

    test('coordinate validation enforces latitude/longitude ranges', () {
      expect(isValidCoordinateQuery('-6.2,106.8'), isTrue);
      expect(isValidCoordinateQuery('90,180'), isTrue);
      expect(isValidCoordinateQuery('91,0'), isFalse);
      expect(isValidCoordinateQuery('0,181'), isFalse);
      expect(isValidCoordinateQuery('abc'), isFalse);
      expect(isValidCoordinateQuery(''), isFalse);
    });
  });

  group('Launcher fallback', () {
    test('opens externally first and does not fall back on success', () async {
      final recorder = _RecordingLauncher([true]);
      final launcher = ExternalNavigationLauncher(launch: recorder.call);

      final outcome = await launcher.open(
        task: _task(),
        target: ExternalNavigationTarget.destination,
      );

      expect(outcome, ExternalNavigationOutcome.opened);
      expect(recorder.calls, hasLength(1));
      expect(recorder.calls.first.mode, LaunchMode.externalApplication);
      expect(
        recorder.calls.first.uri.queryParameters['travelmode'],
        'two-wheeler',
      );
    });

    test('falls back to the platform default (browser) when needed', () async {
      final recorder = _RecordingLauncher([false, true]);
      final launcher = ExternalNavigationLauncher(launch: recorder.call);

      final outcome = await launcher.open(
        task: _task(vehicle: 'Mobil'),
        target: ExternalNavigationTarget.pickup,
      );

      expect(outcome, ExternalNavigationOutcome.opened);
      expect(recorder.calls, hasLength(2));
      expect(recorder.calls[0].mode, LaunchMode.externalApplication);
      expect(recorder.calls[1].mode, LaunchMode.platformDefault);
      expect(recorder.calls[1].uri.queryParameters['travelmode'], 'driving');
    });

    test('reports failure when both launch attempts fail', () async {
      final recorder = _RecordingLauncher([false, false]);
      final launcher = ExternalNavigationLauncher(launch: recorder.call);

      final outcome = await launcher.open(
        task: _task(),
        target: ExternalNavigationTarget.destination,
      );

      expect(outcome, ExternalNavigationOutcome.failed);
      expect(recorder.calls, hasLength(2));
    });

    test('a thrown launch exception is handled', () async {
      var calls = 0;
      final launcher = ExternalNavigationLauncher(
        launch: (uri, mode) async {
          calls++;
          throw StateError('no activity');
        },
      );

      final outcome = await launcher.open(
        task: _task(),
        target: ExternalNavigationTarget.destination,
      );

      expect(outcome, ExternalNavigationOutcome.failed);
      expect(calls, 2);
    });

    test('empty address and ineligible status never launch', () async {
      final recorder = _RecordingLauncher([true]);
      final launcher = ExternalNavigationLauncher(launch: recorder.call);

      final empty = await launcher.open(
        task: _task(pickup: ''),
        target: ExternalNavigationTarget.pickup,
      );
      final ineligible = await launcher.open(
        task: _task(status: TaskStatus.COMPLETED),
        target: ExternalNavigationTarget.destination,
      );

      expect(empty, ExternalNavigationOutcome.emptyDestination);
      expect(ineligible, ExternalNavigationOutcome.ineligible);
      expect(recorder.calls, isEmpty);
    });
  });
}
