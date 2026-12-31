import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:dispatch_tracking/core/constants/enums.dart';
import 'package:dispatch_tracking/core/services/location_service.dart';
import 'package:dispatch_tracking/core/services/location_tracking_state.dart';
import 'package:dispatch_tracking/features/auth/domain/user_model.dart';
import 'package:dispatch_tracking/features/tracking/data/tracking_repository.dart';
import 'package:dispatch_tracking/features/tracking/domain/driver_location_model.dart';
import 'package:dispatch_tracking/features/tracking/presentation/tracking_provider.dart';

class _FakeTrackingRepository implements TrackingRepository {
  _FakeTrackingRepository({Map<String, DriverLocation>? initial})
    : initial = initial ?? {};

  Map<String, DriverLocation> initial;
  DriverLocation? driverLocation;
  final StreamController<Map<String, DriverLocation>> controller =
      StreamController<Map<String, DriverLocation>>.broadcast();
  final StreamController<DriverLocation?> driverController =
      StreamController<DriverLocation?>.broadcast();

  int streamListenCalls = 0;
  int streamCancelCalls = 0;
  int driverStreamListenCalls = 0;
  int driverStreamCancelCalls = 0;
  String? lastDriverStreamId;

  @override
  Future<void> updateLocation({
    required String driverId,
    required double latitude,
    required double longitude,
  }) async {}

  @override
  Future<void> stopTracking(String driverId) async {}

  @override
  Future<DriverLocation?> getDriverLocation(String driverId) async {
    return driverLocation;
  }

  @override
  Stream<DriverLocation?> getDriverLocationStream(String driverId) {
    driverStreamListenCalls++;
    lastDriverStreamId = driverId;
    driverController.onCancel = () {
      driverStreamCancelCalls++;
    };
    return driverController.stream;
  }

  @override
  Future<Map<String, DriverLocation>> getAllLocations() async => initial;

  @override
  Stream<Map<String, DriverLocation>> getAllLocationsStream() {
    streamListenCalls++;
    controller.onCancel = () {
      streamCancelCalls++;
    };
    return controller.stream;
  }
}

class _FakeLocationService extends LocationService {
  _FakeLocationService(TrackingRepository repository, {this.startResult = true})
    : super(trackingRepository: repository);

  final bool startResult;
  int startCalls = 0;
  int stopCalls = 0;
  final List<String> startedDrivers = [];
  Completer<bool>? startGate;
  LocationTrackingState stateOverride = LocationTrackingState.stopped;

  @override
  LocationTrackingState get state => stateOverride;

  @override
  bool get isTracking =>
      stateOverride == LocationTrackingState.tracking ||
      stateOverride == LocationTrackingState.serviceError;

  @override
  Future<bool> startTracking(String driverId) async {
    startCalls++;
    startedDrivers.add(driverId);
    final result = startGate == null ? startResult : await startGate!.future;
    stateOverride = result
        ? LocationTrackingState.tracking
        : LocationTrackingState.permissionDenied;
    return result;
  }

  @override
  Future<void> stopTracking() async {
    stopCalls++;
    stateOverride = LocationTrackingState.stopped;
  }

  @override
  void dispose() {
    // The real service stops geolocation streams; tests only exercise the
    // provider's location subscription.
  }
}

DriverLocation _location(double lat, double lng) {
  return DriverLocation(
    latitude: lat,
    longitude: lng,
    updatedAt: DateTime(2026, 1, 1, 10),
  );
}

AppUser _user(String id, {UserRole role = UserRole.DRIVER}) {
  return AppUser(
    id: id,
    name: 'User $id',
    email: '$id@example.test',
    phone: '',
    role: role,
    createdAt: DateTime(2026, 1, 1),
    updatedAt: DateTime(2026, 1, 1),
  );
}

void main() {
  late _FakeTrackingRepository repository;
  late _FakeLocationService locationService;
  late TrackingProvider provider;

  void createProvider({bool startResult = true}) {
    locationService = _FakeLocationService(
      repository,
      startResult: startResult,
    );
    provider = TrackingProvider(
      trackingRepository: repository,
      locationService: locationService,
    );
  }

  setUp(() {
    repository = _FakeTrackingRepository(
      initial: {'driver-1': _location(-6.2, 106.8)},
    );
    repository.driverLocation = _location(-6.2, 106.8);
    createProvider();
  });

  tearDown(() async {
    provider.dispose();
    await repository.controller.close();
    await repository.driverController.close();
  });

  group('TrackingProvider live locations', () {
    test('loads initial locations and applies realtime updates', () async {
      await provider.listenToAllLocations();

      expect(provider.allLocations.keys, ['driver-1']);
      expect(provider.allLocations['driver-1']!.latitude, -6.2);

      repository.controller.add({
        'driver-1': _location(-6.1, 106.7),
        'driver-2': _location(-6.3, 106.9),
      });
      await Future<void>.delayed(Duration.zero);

      expect(repository.streamListenCalls, 1);
      expect(provider.allLocations.length, 2);
      expect(provider.allLocations['driver-1']!.latitude, -6.1);
      expect(provider.allLocations['driver-2']!.longitude, 106.9);
    });

    test('listening again replaces the previous subscription', () async {
      await provider.listenToAllLocations();
      await provider.listenToAllLocations();

      expect(repository.streamListenCalls, 2);
      expect(repository.streamCancelCalls, greaterThanOrEqualTo(1));
      expect(repository.controller.hasListener, isTrue);
      expect(provider.allLocations.length, 1);
    });

    test('dispose cancels the location subscription', () async {
      await provider.listenToAllLocations();
      expect(repository.controller.hasListener, isTrue);

      provider.dispose();

      expect(repository.controller.hasListener, isFalse);
      // Recreate the provider so tearDown has something valid to dispose.
      createProvider();
    });
  });

  group('TrackingProvider driver location subscription', () {
    test('loads the initial driver location and applies updates', () async {
      await provider.listenToDriverLocation('driver-1');

      expect(provider.driverLocation!.latitude, -6.2);
      expect(repository.driverStreamListenCalls, 1);
      expect(repository.lastDriverStreamId, 'driver-1');

      repository.driverController.add(_location(-6.15, 106.75));
      await Future<void>.delayed(Duration.zero);

      expect(provider.driverLocation!.latitude, -6.15);
      expect(provider.driverLocation!.longitude, 106.75);
    });

    test(
      'listening twice for the same driver does not duplicate the stream',
      () async {
        await provider.listenToDriverLocation('driver-1');
        await provider.listenToDriverLocation('driver-1');
        await provider.listenToDriverLocation('driver-1');

        expect(repository.driverStreamListenCalls, 1);
        expect(repository.driverController.hasListener, isTrue);
      },
    );

    test('a different driver replaces the previous subscription', () async {
      await provider.listenToDriverLocation('driver-1');
      repository.driverLocation = _location(-6.3, 106.9);
      await provider.listenToDriverLocation('driver-2');

      expect(repository.driverStreamListenCalls, 2);
      expect(repository.lastDriverStreamId, 'driver-2');
      expect(repository.driverStreamCancelCalls, greaterThanOrEqualTo(1));
      expect(provider.driverLocation!.latitude, -6.3);
    });

    test(
      'stopListeningToDriverLocation cancels and clears the state',
      () async {
        await provider.listenToDriverLocation('driver-1');
        expect(provider.driverLocation, isNotNull);

        provider.stopListeningToDriverLocation();

        expect(repository.driverStreamCancelCalls, 1);
        expect(repository.driverController.hasListener, isFalse);
        expect(provider.driverLocation, isNull);
      },
    );

    test('after stopping, the same driver can subscribe again', () async {
      await provider.listenToDriverLocation('driver-1');
      provider.stopListeningToDriverLocation();
      await provider.listenToDriverLocation('driver-1');

      expect(repository.driverStreamListenCalls, 2);
      expect(repository.driverController.hasListener, isTrue);
    });

    test('the admin subscription is untouched by the driver stop', () async {
      await provider.listenToAllLocations();
      await provider.listenToDriverLocation('driver-1');

      provider.stopListeningToDriverLocation();

      expect(repository.controller.hasListener, isTrue);
      expect(provider.allLocations.length, 1);
    });

    test('dispose cancels both subscriptions', () async {
      await provider.listenToAllLocations();
      await provider.listenToDriverLocation('driver-1');

      provider.dispose();

      expect(repository.controller.hasListener, isFalse);
      expect(repository.driverController.hasListener, isFalse);
      createProvider();
    });
  });

  group('TrackingProvider GPS errors', () {
    test('a denied permission surfaces a controlled error', () async {
      provider.dispose();
      createProvider(startResult: false);

      final started = await provider.startTracking('driver-1');

      expect(started, isFalse);
      expect(provider.isTracking, isFalse);
      expect(provider.error, contains('Izin lokasi'));
      expect(locationService.startCalls, 1);
    });

    test('a successful start clears the previous error', () async {
      provider.dispose();
      createProvider(startResult: false);
      await provider.startTracking('driver-1');
      expect(provider.error, isNotNull);

      provider.dispose();
      createProvider(startResult: true);
      final started = await provider.startTracking('driver-1');

      expect(started, isTrue);
      expect(provider.isTracking, isTrue);
      expect(provider.error, isNull);
    });

    test('stopping tracking updates state', () async {
      await provider.startTracking('driver-1');
      await provider.stopTracking();

      expect(provider.isTracking, isFalse);
      expect(locationService.stopCalls, 1);
    });
  });

  group('TrackingProvider authentication-driven lifecycle', () {
    test('driver login starts the existing publisher exactly once', () async {
      await provider.reconcileTrackingForUser(_user('driver-1'));

      expect(locationService.startedDrivers, ['driver-1']);
      expect(provider.isTracking, isTrue);
      expect(provider.trackedDriverId, 'driver-1');
    });

    test('admin login never starts driver GPS', () async {
      await provider.reconcileTrackingForUser(
        _user('admin-1', role: UserRole.ADMIN),
      );

      expect(locationService.startCalls, 0);
      expect(provider.isTracking, isFalse);
      expect(provider.trackedDriverId, isNull);
    });

    test('an unauthenticated session never starts driver GPS', () async {
      await provider.reconcileTrackingForUser(null);

      expect(locationService.startCalls, 0);
      expect(provider.isTracking, isFalse);
    });

    test('duplicate auth events do not create a second publisher', () async {
      final user = _user('driver-1');
      await provider.reconcileTrackingForUser(user);
      await provider.reconcileTrackingForUser(user);
      await provider.reconcileTrackingForUser(user);

      expect(locationService.startCalls, 1);
      expect(locationService.startedDrivers, ['driver-1']);
    });

    test(
      'a token refresh for the same driver does not restart tracking',
      () async {
        final user = _user('driver-1');
        await provider.reconcileTrackingForUser(user);
        // Supabase can notify again with the same profile on token refresh.
        await provider.reconcileTrackingForUser(user.copyWith(name: 'Renamed'));

        expect(locationService.startCalls, 1);
      },
    );

    test('a restored driver session reconciles the publisher', () async {
      // initialize() restores the session, then the auth gate reconciles.
      await provider.reconcileTrackingForUser(_user('driver-1'));

      expect(locationService.startedDrivers, ['driver-1']);
      expect(provider.isTracking, isTrue);
    });

    test('a restored admin session does not start GPS', () async {
      await provider.reconcileTrackingForUser(
        _user('admin-1', role: UserRole.ADMIN),
      );

      expect(locationService.startCalls, 0);
    });

    test('logging out stops the publisher', () async {
      await provider.reconcileTrackingForUser(_user('driver-1'));
      await provider.reconcileTrackingForUser(null);

      expect(locationService.stopCalls, greaterThanOrEqualTo(1));
      expect(provider.isTracking, isFalse);
      expect(provider.trackedDriverId, isNull);
    });

    test('switching Driver A to Driver B stops A before starting B', () async {
      await provider.reconcileTrackingForUser(_user('driver-a'));
      await provider.reconcileTrackingForUser(_user('driver-b'));

      expect(locationService.startedDrivers, ['driver-a', 'driver-b']);
      expect(locationService.stopCalls, 1);
      expect(provider.trackedDriverId, 'driver-b');
    });

    test('repeated stops are safe', () async {
      await provider.reconcileTrackingForUser(_user('driver-1'));
      await provider.stopTracking();
      await provider.stopTracking();
      await provider.stopTracking();

      expect(provider.isTracking, isFalse);
      expect(provider.trackedDriverId, isNull);
    });

    test('a permission result after logout cannot start tracking', () async {
      locationService.startGate = Completer<bool>();
      final pending = provider.reconcileTrackingForUser(_user('driver-1'));
      await Future<void>.delayed(Duration.zero);

      await provider.stopTracking();
      locationService.startGate!.complete(true);
      await pending;

      expect(provider.isTracking, isFalse);
      expect(provider.trackedDriverId, isNull);
    });
  });

  group('Tracking lifecycle is independent of tasks', () {
    late String taskDetail;
    late String dashboard;
    late String locationServiceSource;

    setUpAll(() {
      taskDetail = File(
        'lib/features/tasks/presentation/task_detail_screen.dart',
      ).readAsStringSync();
      dashboard = File(
        'lib/features/auth/presentation/driver_dashboard_screen.dart',
      ).readAsStringSync();
      locationServiceSource = File('lib/core/services/location_service.dart')
          .readAsStringSync();
    });

    test('accepting or completing a task no longer controls GPS', () {
      expect(taskDetail, isNot(contains('.startTracking(auth.userId)')));
      expect(taskDetail, isNot(contains('.stopTracking()')));
    });

    test('the driver dashboard does not gate tracking on task status', () {
      expect(dashboard, isNot(contains('_checkAndStartTracking')));
      expect(dashboard, isNot(contains('.startTracking(auth.userId)')));
      expect(dashboard, contains('resumeTrackingForUser'));
    });

    test('stopping the publisher preserves the last known location row', () {
      expect(
        locationServiceSource,
        isNot(contains('_trackingRepository.stopTracking')),
      );
    });
  });
}
