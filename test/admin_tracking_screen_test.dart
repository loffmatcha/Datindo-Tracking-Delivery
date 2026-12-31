import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:dispatch_tracking/core/errors/result.dart';
import 'package:dispatch_tracking/core/services/location_service.dart';
import 'package:dispatch_tracking/features/drivers/data/driver_repository.dart';
import 'package:dispatch_tracking/features/drivers/domain/driver_model.dart';
import 'package:dispatch_tracking/features/drivers/presentation/driver_provider.dart';
import 'package:dispatch_tracking/features/tracking/data/tracking_repository.dart';
import 'package:dispatch_tracking/features/tracking/domain/driver_location_model.dart';
import 'package:dispatch_tracking/features/tracking/domain/location_freshness.dart';
import 'package:dispatch_tracking/features/tracking/presentation/admin_tracking_screen.dart';
import 'package:dispatch_tracking/features/tracking/presentation/tracking_provider.dart';

class _FakeTrackingRepository implements TrackingRepository {
  final StreamController<Map<String, DriverLocation>> controller =
      StreamController<Map<String, DriverLocation>>.broadcast();
  Map<String, DriverLocation> initial = {};

  int streamListenCalls = 0;

  @override
  Future<void> updateLocation({
    required String driverId,
    required double latitude,
    required double longitude,
  }) async {}

  @override
  Future<void> stopTracking(String driverId) async {}

  @override
  Future<DriverLocation?> getDriverLocation(String driverId) async => null;

  @override
  Stream<DriverLocation?> getDriverLocationStream(String driverId) {
    return Stream<DriverLocation?>.empty();
  }

  @override
  Future<Map<String, DriverLocation>> getAllLocations() async => initial;

  @override
  Stream<Map<String, DriverLocation>> getAllLocationsStream() {
    streamListenCalls++;
    return controller.stream;
  }
}

class _FakeDriverRepository implements DriverRepository {
  _FakeDriverRepository({this.drivers = const []});

  final List<Driver> drivers;

  @override
  Stream<List<Driver>> getDriversStream() => Stream.value(drivers);

  @override
  Future<Result<List<Driver>>> getDrivers() async {
    return Result.success(drivers);
  }

  @override
  Future<Result<Driver>> getDriver(String driverId) async {
    return Result.failure('not used');
  }

  @override
  Future<Result<void>> createDriver(Driver driver) async {
    return Result.success(null);
  }

  @override
  Future<Result<void>> updateDriver(Driver driver) async {
    return Result.success(null);
  }

  @override
  Future<Result<void>> updateOnlineStatus(
    String driverId,
    bool isOnline,
  ) async {
    return Result.success(null);
  }

  @override
  Future<Result<List<Driver>>> getOnlineDrivers() async {
    return Result.success(drivers);
  }

  @override
  Future<Result<void>> deleteDriver(String driverId) async {
    return Result.success(null);
  }
}

class _FakeLocationService extends LocationService {
  _FakeLocationService(TrackingRepository repository)
    : super(trackingRepository: repository);

  @override
  void dispose() {}
}

Driver _driver() {
  return Driver(
    id: 'driver-1',
    vehicleType: 'Motor',
    licensePlate: '',
    isOnline: true,
    createdAt: DateTime(2026, 1, 1),
    updatedAt: DateTime(2026, 1, 1),
    name: 'Budi',
  );
}

DriverLocation _location(double lat, double lng) {
  return DriverLocation(
    latitude: lat,
    longitude: lng,
    updatedAt: DateTime(2026, 1, 1, 10),
  );
}

void main() {
  late _FakeTrackingRepository trackingRepository;
  late _FakeDriverRepository driverRepository;
  late TrackingProvider trackingProvider;
  late DriverProvider driverProvider;

  setUp(() {
    trackingRepository = _FakeTrackingRepository();
    driverRepository = _FakeDriverRepository(drivers: [_driver()]);
    trackingProvider = TrackingProvider(
      trackingRepository: trackingRepository,
      locationService: _FakeLocationService(trackingRepository),
    );
    driverProvider = DriverProvider(driverRepository: driverRepository);
  });

  Future<void> pumpScreen(
    WidgetTester tester, {
    DateTime Function()? clock,
  }) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<TrackingProvider>.value(
            value: trackingProvider,
          ),
          ChangeNotifierProvider<DriverProvider>.value(value: driverProvider),
        ],
        child: MaterialApp(
          home: AdminTrackingScreen(
            clock: clock ?? DateTime.now,
            freshnessPolicy: const LocationFreshnessPolicy(
              freshWindow: Duration(seconds: 30),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Future<void> disposeScreen(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await tester.pump();
  }

  tearDown(() async {
    trackingProvider.dispose();
    driverProvider.dispose();
    await trackingRepository.controller.close();
  });

  group('AdminTrackingScreen map configuration', () {
    testWidgets('shows a controlled state when no API key is configured', (
      tester,
    ) async {
      await pumpScreen(tester);

      expect(find.text('Peta belum dikonfigurasi'), findsOneWidget);
      expect(
        find.text('Isi GEOAPIFY_API_KEY saat build atau run aplikasi.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('--dart-define=GEOAPIFY_API_KEY'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      await disposeScreen(tester);
    });

    testWidgets('renders realtime driver locations without extra streams', (
      tester,
    ) async {
      await pumpScreen(tester);

      trackingRepository.controller.add({'driver-1': _location(-6.2, 106.8)});
      await tester.pump();
      await tester.pump();

      expect(find.text('1 Driver Terlihat'), findsOneWidget);
      expect(find.text('Budi'), findsWidgets);
      expect(trackingRepository.streamListenCalls, 1);

      await disposeScreen(tester);
    });

    testWidgets('labels fresh and stale locations from the server timestamp', (
      tester,
    ) async {
      final now = DateTime(2026, 3, 1, 10, 0, 30);
      trackingRepository.initial = {
        'fresh': DriverLocation(
          latitude: -6.2,
          longitude: 106.8,
          updatedAt: now.subtract(const Duration(seconds: 10)),
        ),
        'stale': DriverLocation(
          latitude: -6.3,
          longitude: 106.9,
          updatedAt: now.subtract(const Duration(minutes: 5)),
        ),
      };

      await pumpScreen(tester, clock: () => now);

      expect(find.text('2 Driver Terlihat'), findsOneWidget);
      expect(find.text('Live'), findsOneWidget);
      expect(find.textContaining('Stale'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await disposeScreen(tester);
    });

    testWidgets('stops listening after the screen is disposed', (tester) async {
      await pumpScreen(tester);
      await disposeScreen(tester);

      trackingRepository.controller.add({'driver-1': _location(-6.2, 106.8)});
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(trackingRepository.streamListenCalls, 1);
    });
  });
}
