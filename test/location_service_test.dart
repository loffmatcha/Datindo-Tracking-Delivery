import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';

import 'package:dispatch_tracking/core/services/location_platform.dart';
import 'package:dispatch_tracking/core/services/location_service.dart';
import 'package:dispatch_tracking/core/services/location_tracking_state.dart';
import 'package:dispatch_tracking/features/tracking/data/tracking_repository.dart';
import 'package:dispatch_tracking/features/tracking/domain/driver_location_model.dart';

class _RecordingTrackingRepository implements TrackingRepository {
  final List<({String driverId, double latitude, double longitude})> writes =
      [];
  int deleteCalls = 0;
  int writeAttempts = 0;
  bool failWrites = false;

  @override
  Future<void> updateLocation({
    required String driverId,
    required double latitude,
    required double longitude,
  }) async {
    writeAttempts++;
    if (failWrites) throw StateError('offline');
    writes.add((driverId: driverId, latitude: latitude, longitude: longitude));
  }

  @override
  Future<void> stopTracking(String driverId) async {
    deleteCalls++;
  }

  @override
  Future<DriverLocation?> getDriverLocation(String driverId) async => null;

  @override
  Stream<DriverLocation?> getDriverLocationStream(String driverId) =>
      const Stream.empty();

  @override
  Future<Map<String, DriverLocation>> getAllLocations() async => {};

  @override
  Stream<Map<String, DriverLocation>> getAllLocationsStream() =>
      const Stream.empty();
}

class _FakeLocationPlatform implements LocationPlatform {
  bool serviceEnabled = true;
  LocationPermission checkResult = LocationPermission.whileInUse;
  LocationPermission requestResult = LocationPermission.whileInUse;
  Completer<LocationPermission>? permissionGate;
  bool throwOnStream = false;

  final List<StreamController<Position>> streams = [];
  int getPositionStreamCalls = 0;
  int requestPermissionCalls = 0;
  int openAppSettingsCalls = 0;
  int openLocationSettingsCalls = 0;

  @override
  Future<bool> isLocationServiceEnabled() async => serviceEnabled;

  @override
  Future<LocationPermission> checkPermission() async => checkResult;

  @override
  Future<LocationPermission> requestPermission() async {
    requestPermissionCalls++;
    if (permissionGate != null) return permissionGate!.future;
    return requestResult;
  }

  @override
  Stream<Position> getPositionStream({
    required LocationSettings locationSettings,
  }) {
    getPositionStreamCalls++;
    if (throwOnStream) throw StateError('stream unavailable');
    final controller = StreamController<Position>.broadcast();
    streams.add(controller);
    return controller.stream;
  }

  @override
  Future<bool> openAppSettings() async {
    openAppSettingsCalls++;
    return true;
  }

  @override
  Future<bool> openLocationSettings() async {
    openLocationSettingsCalls++;
    return true;
  }
}

Position _position(
  double lat,
  double lng, {
  double accuracy = 5,
  DateTime? timestamp,
  bool isMocked = false,
}) {
  return Position(
    latitude: lat,
    longitude: lng,
    timestamp: timestamp ?? DateTime(2026, 1, 1, 10),
    accuracy: accuracy,
    altitude: 0,
    altitudeAccuracy: 0,
    heading: 0,
    headingAccuracy: 0,
    speed: 0,
    speedAccuracy: 0,
    isMocked: isMocked,
  );
}

void main() {
  late _RecordingTrackingRepository repository;
  late _FakeLocationPlatform platform;
  late LocationService service;

  setUp(() {
    repository = _RecordingTrackingRepository();
    platform = _FakeLocationPlatform();
    service = LocationService(
      trackingRepository: repository,
      platform: platform,
    );
  });

  tearDown(() async {
    service.dispose();
    for (final controller in platform.streams) {
      if (!controller.isClosed) await controller.close();
    }
  });

  group('LocationService publisher lifecycle', () {
    test(
      'publishes positions through the existing repository contract',
      () async {
        final started = await service.startTracking('driver-a');
        expect(started, isTrue);
        expect(service.isTracking, isTrue);
        expect(service.state, LocationTrackingState.tracking);
        expect(platform.getPositionStreamCalls, 1);

        platform.streams.single.add(_position(-6.2, 106.8));
        await Future<void>.delayed(Duration.zero);

        expect(repository.writes, hasLength(1));
        expect(repository.writes.single.driverId, 'driver-a');
        expect(repository.writes.single.latitude, -6.2);
        expect(repository.writes.single.longitude, 106.8);
      },
    );

    test('concurrent starts share one operation and one stream', () async {
      final first = service.startTracking('driver-a');
      final second = service.startTracking('driver-a');

      expect(await first, isTrue);
      expect(await second, isTrue);
      expect(platform.getPositionStreamCalls, 1);
    });

    test('starting again for the same driver is a no-op', () async {
      await service.startTracking('driver-a');
      await service.startTracking('driver-a');
      await service.startTracking('driver-a');

      expect(platform.getPositionStreamCalls, 1);
    });

    test(
      'switching drivers cancels the old stream and never writes for it',
      () async {
        await service.startTracking('driver-a');
        await service.startTracking('driver-b');

        expect(platform.getPositionStreamCalls, 2);
        expect(platform.streams[0].hasListener, isFalse);
        expect(service.currentDriverId, 'driver-b');

        platform.streams[0].add(_position(-1, 1));
        await Future<void>.delayed(Duration.zero);
        expect(repository.writes, isEmpty);

        platform.streams[1].add(_position(-2, 2));
        await Future<void>.delayed(Duration.zero);
        expect(repository.writes.single.driverId, 'driver-b');
      },
    );

    test(
      'switching drivers during a permission prompt starts only the new one',
      () async {
        platform.checkResult = LocationPermission.denied;
        final gateA = Completer<LocationPermission>();
        platform.permissionGate = gateA;

        final driverA = service.startTracking('driver-a');
        await Future<void>.delayed(Duration.zero);

        // Driver B's permission request resolves immediately.
        platform.permissionGate = null;
        final driverB = service.startTracking('driver-b');

        expect(await driverB, isTrue);
        expect(platform.getPositionStreamCalls, 1);
        expect(service.currentDriverId, 'driver-b');

        // Driver A's prompt arrives late and must not replace B's stream.
        gateA.complete(LocationPermission.whileInUse);
        expect(await driverA, isFalse);
        expect(platform.getPositionStreamCalls, 1);
        expect(service.currentDriverId, 'driver-b');
      },
    );

    test('stop cancels the stream and drops later callbacks', () async {
      await service.startTracking('driver-a');
      await service.stopTracking();

      expect(service.state, LocationTrackingState.stopped);
      expect(service.isTracking, isFalse);
      expect(platform.streams.single.hasListener, isFalse);

      platform.streams.single.add(_position(-6.2, 106.8));
      await Future<void>.delayed(Duration.zero);
      expect(repository.writes, isEmpty);
    });

    test('stop preserves the last known location row', () async {
      await service.startTracking('driver-a');
      await service.stopTracking();

      expect(repository.deleteCalls, 0);
    });

    test('repeated stop calls are safe', () async {
      await service.startTracking('driver-a');
      await service.stopTracking();
      await service.stopTracking();
      await service.stopTracking();

      expect(service.state, LocationTrackingState.stopped);
    });
  });

  group('LocationService permissions and errors', () {
    test('a denied permission never starts a stream', () async {
      platform.checkResult = LocationPermission.denied;
      platform.requestResult = LocationPermission.denied;

      final started = await service.startTracking('driver-a');

      expect(started, isFalse);
      expect(platform.requestPermissionCalls, 1);
      expect(platform.getPositionStreamCalls, 0);
      expect(service.state, LocationTrackingState.permissionDenied);
      expect(service.lastError, contains('Izin lokasi'));
    });

    test('a permanently denied permission is surfaced separately', () async {
      platform.checkResult = LocationPermission.denied;
      platform.requestResult = LocationPermission.deniedForever;

      final started = await service.startTracking('driver-a');

      expect(started, isFalse);
      expect(service.state, LocationTrackingState.permissionDeniedForever);
    });

    test('disabled device location is surfaced without prompting', () async {
      platform.serviceEnabled = false;

      final started = await service.startTracking('driver-a');

      expect(started, isFalse);
      expect(platform.requestPermissionCalls, 0);
      expect(platform.getPositionStreamCalls, 0);
      expect(service.state, LocationTrackingState.locationDisabled);
    });

    test('a stop during the permission prompt prevents the start', () async {
      platform.checkResult = LocationPermission.denied;
      platform.permissionGate = Completer<LocationPermission>();

      final pending = service.startTracking('driver-a');
      await Future<void>.delayed(Duration.zero);
      await service.stopTracking();

      platform.permissionGate!.complete(LocationPermission.whileInUse);
      expect(await pending, isFalse);
      expect(platform.getPositionStreamCalls, 0);
      expect(service.state, LocationTrackingState.stopped);
    });

    test(
      'a stream error is reported and recovers on the next position',
      () async {
        await service.startTracking('driver-a');
        platform.streams.single.addError(StateError('gps lost'));
        await Future<void>.delayed(Duration.zero);

        expect(service.state, LocationTrackingState.serviceError);
        expect(service.lastError, contains('GPS'));

        platform.streams.single.add(_position(-6.2, 106.8));
        await Future<void>.delayed(Duration.zero);

        expect(service.state, LocationTrackingState.tracking);
        expect(repository.writes, hasLength(1));
      },
    );

    test('a stream creation failure reports serviceError', () async {
      platform.throwOnStream = true;

      final started = await service.startTracking('driver-a');

      expect(started, isFalse);
      expect(service.state, LocationTrackingState.serviceError);
    });

    test('opening settings is delegated without starting GPS', () async {
      await service.openAppSettings();
      await service.openLocationSettings();

      expect(platform.openAppSettingsCalls, 1);
      expect(platform.openLocationSettingsCalls, 1);
      expect(platform.getPositionStreamCalls, 0);
    });

    test(
      'write failures are dropped and recovery sends only the latest',
      () async {
        repository.failWrites = true;
        await service.startTracking('driver-a');

        platform.streams.single.add(_position(-1, 1));
        await Future<void>.delayed(Duration.zero);
        platform.streams.single.add(_position(-2, 2));
        await Future<void>.delayed(Duration.zero);

        expect(repository.writes, isEmpty);
        expect(repository.writeAttempts, 2);

        repository.failWrites = false;
        platform.streams.single.add(_position(-3, 3));
        await Future<void>.delayed(Duration.zero);

        expect(repository.writes, hasLength(1));
        expect(repository.writes.single.latitude, -3);
      },
    );
  });

  group('LocationService latest fix selection', () {
    test(
      'a newer coarse fused fix does not replace a fresh accurate fix',
      () async {
        await service.startTracking('driver-a');
        final stream = platform.streams.single;
        final base = DateTime(2026, 1, 1, 10);

        stream.add(
          _position(-6.2, 106.8, accuracy: 5, timestamp: base),
        );
        await Future<void>.delayed(Duration.zero);
        stream.add(
          _position(
            -6.21,
            106.81,
            accuracy: 56,
            timestamp: base.add(const Duration(seconds: 5)),
          ),
        );
        await Future<void>.delayed(Duration.zero);

        expect(service.latestPosition.value, isNotNull);
        expect(service.latestPosition.value!.accuracy, 5);
        expect(service.latestPosition.value!.latitude, -6.2);
      },
    );

    test('a fresh coarse fix replaces a stale accurate fix', () async {
      await service.startTracking('driver-a');
      final stream = platform.streams.single;
      final base = DateTime(2026, 1, 1, 10);

      stream.add(_position(-6.2, 106.8, accuracy: 5, timestamp: base));
      await Future<void>.delayed(Duration.zero);
      stream.add(
        _position(
          -6.21,
          106.81,
          accuracy: 56,
          timestamp: base.add(const Duration(seconds: 20)),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(service.latestPosition.value, isNotNull);
      expect(service.latestPosition.value!.accuracy, 56);
      expect(service.latestPosition.value!.latitude, -6.21);
    });

    test('a significantly older replayed fix is ignored', () async {
      await service.startTracking('driver-a');
      final stream = platform.streams.single;
      final base = DateTime(2026, 1, 1, 10);

      stream.add(
        _position(-6.2, 106.8, accuracy: 20, timestamp: base),
      );
      await Future<void>.delayed(Duration.zero);
      stream.add(
        _position(
          -6.3,
          106.9,
          accuracy: 2,
          timestamp: base.subtract(const Duration(seconds: 20)),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(service.latestPosition.value, isNotNull);
      expect(service.latestPosition.value!.latitude, -6.2);
      expect(service.latestPosition.value!.accuracy, 20);
    });

    test('mock locations are rejected and never published', () async {
      await service.startTracking('driver-a');
      final stream = platform.streams.single;

      stream.add(_position(-6.2, 106.8, isMocked: true));
      await Future<void>.delayed(Duration.zero);

      expect(repository.writes, isEmpty);
      expect(service.latestPosition.value, isNull);
    });
  });
}
