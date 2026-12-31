import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:dispatch_tracking/core/constants/enums.dart';
import 'package:dispatch_tracking/core/geo/geo_point.dart';
import 'package:dispatch_tracking/features/navigation/domain/geoapify_place.dart';
import 'package:dispatch_tracking/features/navigation/domain/geocode_result.dart';
import 'package:dispatch_tracking/features/navigation/domain/navigation_gateways.dart';
import 'package:dispatch_tracking/features/navigation/domain/navigation_route.dart';
import 'package:dispatch_tracking/features/navigation/domain/navigation_target.dart';
import 'package:dispatch_tracking/features/navigation/domain/route_profile.dart';
import 'package:dispatch_tracking/features/navigation/domain/route_result.dart';
import 'package:dispatch_tracking/features/navigation/presentation/navigation_controller.dart';
import 'package:dispatch_tracking/features/tasks/domain/task_model.dart';

class _FakeGeocoding implements GeocodingGateway {
  final Map<String, GeocodeResult> results = {};
  final Map<String, Completer<GeocodeResult>> pending = {};
  final List<String> requests = [];
  final List<bool> forceFlags = [];

  @override
  Future<GeocodeResult> geocode(String address, {bool forceRefresh = false}) {
    requests.add(address);
    forceFlags.add(forceRefresh);
    final completer = pending[address];
    if (completer != null) return completer.future;
    return Future.value(
      results[address] ?? GeocodeResult.notFound('Alamat tidak ditemukan.'),
    );
  }
}

class _FakeRouting implements RoutingGateway {
  int calls = 0;
  final List<RouteProfile> profiles = [];
  final List<GeoPoint> origins = [];
  final List<GeoPoint> destinations = [];
  Completer<RouteResult>? pending;
  RouteResult Function(GeoPoint origin, GeoPoint destination)? responder;

  @override
  Future<RouteResult> route({
    required GeoPoint origin,
    required GeoPoint destination,
    required RouteProfile profile,
  }) {
    calls++;
    profiles.add(profile);
    origins.add(origin);
    destinations.add(destination);

    final gate = pending;
    if (gate != null) return gate.future;

    final custom = responder;
    if (custom != null) return Future.value(custom(origin, destination));

    return Future.value(
      RouteResult.success(
        NavigationRoute(
          points: [origin, destination],
          distanceMeters: 2500,
          duration: const Duration(minutes: 8),
          profile: profile,
          calculatedAt: DateTime(2026, 12, 13),
        ),
      ),
    );
  }
}

GeoapifyPlace _place(
  double lat,
  double lon, {
  String address = 'Jl. Terdeteksi',
  double confidence = 0.95,
}) {
  return GeoapifyPlace(
    point: GeoPoint(lat, lon),
    formattedAddress: address,
    confidence: confidence,
  );
}

Task _task({
  String id = 'task-1',
  String pickup = 'Kantor A',
  String destination = 'Kantor B',
  String vehicle = 'Motor',
  TaskStatus status = TaskStatus.ACCEPTED,
  DateTime? updatedAt,
}) {
  final stamp = updatedAt ?? DateTime(2026, 12, 13, 10);
  return Task(
    taskId: id,
    adminId: 'admin-1',
    assignedDriverId: 'driver-1',
    taskType: 'Pengiriman Dokumen',
    vehicleRequired: vehicle,
    itemSize: 'Kecil',
    pickupLocation: pickup,
    destinationLocation: destination,
    status: status,
    createdAt: DateTime(2026, 12, 13, 8),
    updatedAt: stamp,
  );
}

const GeoPoint _driver = GeoPoint(-6.2, 106.8);
final GeoPoint _pickupPoint = _place(-6.201, 106.801).point;
final GeoPoint _destinationPoint = _place(-6.21, 106.81).point;

void main() {
  late _FakeGeocoding geocoding;
  late _FakeRouting routing;
  late DateTime now;
  late NavigationController controller;

  NavigationController build({bool hasApiKey = true}) {
    return NavigationController(
      geocoding: geocoding,
      routing: routing,
      clock: () => now,
      hasApiKey: hasApiKey,
    );
  }

  setUp(() {
    now = DateTime(2026, 12, 13, 10);
    geocoding = _FakeGeocoding();
    geocoding.results['Kantor A'] = GeocodeResult.success(
      _place(_pickupPoint.latitude, _pickupPoint.longitude),
    );
    geocoding.results['Kantor B'] = GeocodeResult.success(
      _place(_destinationPoint.latitude, _destinationPoint.longitude),
    );
    routing = _FakeRouting();
    controller = build();
  });

  tearDown(() {
    controller.dispose();
  });

  group('NavigationController setup', () {
    test(
      'geocodes both endpoints once and routes when a position arrives',
      () async {
        controller.updateTask(_task());
        await pumpEventQueue();

        expect(geocoding.requests, ['Kantor A', 'Kantor B']);
        expect(routing.calls, 0);
        expect(controller.hasPosition, isFalse);

        controller.updatePosition(_driver);
        await pumpEventQueue();

        expect(routing.calls, 1);
        expect(routing.profiles.single, RouteProfile.motorcycle);
        expect(routing.origins.single, _driver);
        expect(routing.destinations.single, _pickupPoint);
        expect(controller.route, isNotNull);
        expect(controller.route!.distanceMeters, 2500);
        expect(controller.target, NavigationTarget.pickup);
      },
    );

    test('repeated Realtime echoes do not re-geocode or re-route', () async {
      controller.updateTask(_task());
      await pumpEventQueue();
      controller.updatePosition(_driver);
      await pumpEventQueue();

      for (var i = 0; i < 3; i++) {
        controller.updateTask(_task(updatedAt: now.add(Duration(seconds: i))));
        await pumpEventQueue();
      }

      expect(geocoding.requests.length, 2);
      expect(routing.calls, 1);
    });

    test('vehicle type selects the routing profile', () async {
      controller.updateTask(_task(vehicle: 'Truk'));
      await pumpEventQueue();
      controller.updatePosition(_driver);
      await pumpEventQueue();

      expect(routing.profiles.single, RouteProfile.truck);
    });

    test('a PICKED_UP task starts navigating to the destination', () async {
      controller.updateTask(_task(status: TaskStatus.PICKED_UP));
      await pumpEventQueue();

      expect(controller.target, NavigationTarget.destination);

      controller.updatePosition(_driver);
      await pumpEventQueue();

      expect(routing.destinations.single, _destinationPoint);
    });

    test('a status change to PICKED_UP advances an automatic target', () async {
      controller.updateTask(_task());
      await pumpEventQueue();
      controller.updatePosition(_driver);
      await pumpEventQueue();

      controller.updateTask(_task(status: TaskStatus.PICKED_UP));
      await pumpEventQueue();

      expect(controller.target, NavigationTarget.destination);
      expect(routing.calls, 2);
      expect(routing.destinations.last, _destinationPoint);
    });
  });

  group('NavigationController position updates', () {
    test('ignores a position change smaller than two meters', () async {
      controller.updateTask(_task());
      await pumpEventQueue();
      controller.updatePosition(_driver);
      await pumpEventQueue();

      controller.updatePosition(
        const GeoPoint(_driverLatitude + 0.000001, _driverLongitude),
      );
      await pumpEventQueue();

      expect(controller.position, _driver);
      expect(routing.calls, 1);
    });

    test('ignores invalid coordinates', () async {
      controller.updatePosition(const GeoPoint(200, 200));
      await pumpEventQueue();

      expect(controller.hasPosition, isFalse);
      expect(routing.calls, 0);
    });

    test('does not recalculate on every small GPS update', () async {
      controller.updateTask(_task());
      await pumpEventQueue();
      controller.updatePosition(_driver);
      await pumpEventQueue();
      expect(routing.calls, 1);

      // On the route, ~20 m later, well inside the minimum interval.
      controller.updatePosition(const GeoPoint(-6.1998, 106.801));
      await pumpEventQueue();

      expect(routing.calls, 1);
    });

    test(
      'recalculates after a significant deviation outside the interval',
      () async {
        controller.updateTask(_task());
        await pumpEventQueue();
        controller.updatePosition(_driver);
        await pumpEventQueue();
        expect(routing.calls, 1);

        now = now.add(const Duration(minutes: 1));
        controller.updatePosition(const GeoPoint(-6.2, 106.82));
        await pumpEventQueue();

        expect(routing.calls, 2);
      },
    );
  });

  group('NavigationController target and follow', () {
    test('switching target routes to the destination', () async {
      controller.updateTask(_task());
      await pumpEventQueue();
      controller.updatePosition(_driver);
      await pumpEventQueue();

      controller.setTarget(NavigationTarget.destination);
      await pumpEventQueue();

      expect(controller.target, NavigationTarget.destination);
      expect(routing.calls, 2);
      expect(routing.destinations.last, _destinationPoint);
      expect(controller.route, isNotNull);
    });

    test('a map gesture disables follow and recenter enables it', () async {
      expect(controller.follow, isTrue);

      var notifications = 0;
      controller.addListener(() => notifications++);

      controller.onUserMapGesture();
      expect(controller.follow, isFalse);
      expect(notifications, 1);

      controller.setFollow(false);
      expect(notifications, 1, reason: 'setting the same value is a no-op');

      controller.setFollow(true);
      expect(controller.follow, isTrue);
      expect(notifications, 2);
    });
  });

  group('NavigationController geocoding quality', () {
    test('requires confirmation for an ambiguous pickup', () async {
      final candidate = _place(-6.2, 106.8, confidence: 0.6);
      geocoding.results['Kantor A'] = GeocodeResult.ambiguous(candidate, [
        candidate,
      ]);

      controller.updateTask(_task());
      await pumpEventQueue();
      controller.updatePosition(_driver);
      await pumpEventQueue();

      expect(controller.ambiguityTarget, NavigationTarget.pickup);
      expect(controller.pickupPlace, isNull);
      expect(controller.pickupError, isNull);
      expect(routing.calls, 0);

      controller.confirmAmbiguity(candidate);
      await pumpEventQueue();

      expect(controller.ambiguityTarget, isNull);
      expect(controller.pickupPlace, candidate);
      expect(routing.calls, 1);
      expect(routing.destinations.single, candidate.point);
    });

    test(
      'rejecting an ambiguous pickup blocks routing with an error',
      () async {
        final candidate = _place(-6.2, 106.8, confidence: 0.6);
        geocoding.results['Kantor A'] = GeocodeResult.ambiguous(candidate, [
          candidate,
        ]);

        controller.updateTask(_task());
        await pumpEventQueue();
        controller.updatePosition(_driver);
        await pumpEventQueue();

        controller.rejectAmbiguity();
        await pumpEventQueue();

        expect(controller.ambiguityTarget, isNull);
        expect(controller.pickupPlace, isNull);
        expect(controller.pickupError, isNotNull);
        expect(controller.route, isNull);
        expect(routing.calls, 0);
      },
    );

    test(
      'reports not-found and network errors instead of fabricating a point',
      () async {
        geocoding.results['Kantor A'] = GeocodeResult.networkError();

        controller.updateTask(_task());
        await pumpEventQueue();
        controller.updatePosition(_driver);
        await pumpEventQueue();

        expect(controller.pickupPlace, isNull);
        expect(controller.pickupError, contains('koneksi'));
        expect(controller.route, isNull);
        expect(routing.calls, 0);
      },
    );

    test(
      'missing configuration is surfaced without calling the gateways',
      () async {
        controller = build(hasApiKey: false);

        controller.updateTask(_task());
        await pumpEventQueue();
        controller.updatePosition(_driver);
        await pumpEventQueue();

        expect(geocoding.requests, isEmpty);
        expect(routing.calls, 0);
        expect(controller.pickupError, contains('belum dikonfigurasi'));
        expect(controller.destinationError, contains('belum dikonfigurasi'));
      },
    );

    test('retry forces a fresh lookup for both endpoints', () async {
      controller.updateTask(_task());
      await pumpEventQueue();

      await controller.retryGeocoding();
      await pumpEventQueue();

      expect(geocoding.requests.length, 4);
      expect(geocoding.forceFlags, [false, false, true, true]);
    });
  });

  group('NavigationController errors and races', () {
    test(
      'a routing failure is shown and keeps the previous route cleared',
      () async {
        routing.responder = (origin, destination) => RouteResult.networkError();

        controller.updateTask(_task());
        await pumpEventQueue();
        controller.updatePosition(_driver);
        await pumpEventQueue();

        expect(controller.route, isNull);
        expect(controller.routeError, contains('koneksi'));
      },
    );

    test(
      'an address change during geocoding discards the stale answer',
      () async {
        final first = Completer<GeocodeResult>();
        final second = Completer<GeocodeResult>();
        final third = Completer<GeocodeResult>();
        final fourth = Completer<GeocodeResult>();
        geocoding.pending['Lama A'] = first;
        geocoding.pending['Lama B'] = second;
        geocoding.pending['Baru A'] = third;
        geocoding.pending['Baru B'] = fourth;

        controller.updateTask(_task(pickup: 'Lama A', destination: 'Lama B'));
        await pumpEventQueue();
        expect(geocoding.requests, ['Lama A', 'Lama B']);

        controller.updateTask(_task(pickup: 'Baru A', destination: 'Baru B'));
        await pumpEventQueue();

        first.complete(
          GeocodeResult.success(_place(-1, 1, address: 'Lokasi lama')),
        );
        second.complete(
          GeocodeResult.success(_place(-2, 2, address: 'Lokasi lama')),
        );
        await pumpEventQueue();

        expect(geocoding.requests, ['Lama A', 'Lama B', 'Baru A', 'Baru B']);
        expect(controller.pickupAddress, 'Baru A');

        third.complete(
          GeocodeResult.success(_place(-3, 3, address: 'Lokasi baru')),
        );
        fourth.complete(
          GeocodeResult.success(_place(-4, 4, address: 'Lokasi baru')),
        );
        await pumpEventQueue();

        expect(controller.pickupPlace!.formattedAddress, 'Lokasi baru');
        expect(controller.destinationPlace!.formattedAddress, 'Lokasi baru');
      },
    );

    test('does not retry a failed initial route on every GPS update', () async {
      routing.responder = (origin, destination) => RouteResult.networkError();

      controller.updateTask(_task());
      await pumpEventQueue();
      controller.updatePosition(_driver);
      await pumpEventQueue();
      expect(routing.calls, 1);
      expect(controller.routeError, isNotNull);

      controller.updatePosition(const GeoPoint(-6.1998, 106.801));
      await pumpEventQueue();
      expect(routing.calls, 1);

      now = now.add(const Duration(seconds: 21));
      controller.updatePosition(const GeoPoint(-6.1996, 106.802));
      await pumpEventQueue();
      expect(routing.calls, 2);
    });

    test('a late route answer after disposal is ignored', () async {
      final gate = Completer<RouteResult>();
      routing.pending = gate;

      controller.updateTask(_task());
      await pumpEventQueue();
      controller.updatePosition(_driver);
      await pumpEventQueue();
      expect(routing.calls, 1);

      controller.dispose();
      gate.complete(
        RouteResult.success(
          NavigationRoute(
            points: const [GeoPoint(-6.2, 106.8), GeoPoint(-6.21, 106.81)],
            distanceMeters: 100,
            duration: const Duration(minutes: 1),
            profile: RouteProfile.car,
            calculatedAt: DateTime(2026, 12, 13),
          ),
        ),
      );
      await pumpEventQueue();

      expect(controller.route, isNull);

      // Replace the disposed controller so tearDown has a live instance.
      controller = build();
    });
  });
}

const double _driverLatitude = -6.2;
const double _driverLongitude = 106.8;
