import 'package:flutter_test/flutter_test.dart';

import 'package:dispatch_tracking/core/geo/geo_point.dart';
import 'package:dispatch_tracking/features/navigation/domain/route_recalculator.dart';

const List<GeoPoint> _route = [
  GeoPoint(-6.20, 106.80),
  GeoPoint(-6.19, 106.80),
];

final DateTime _t0 = DateTime(2026, 12, 13, 10);

RouteRecalcDecision _evaluate({
  required GeoPoint origin,
  GeoPoint? routeOrigin = const GeoPoint(-6.20, 106.80),
  String targetKey = 'pickup:-6.19,106.80',
  String? routeTargetKey = 'pickup:-6.19,106.80',
  String profileKey = 'motorcycle',
  String? routeProfileKey = 'motorcycle',
  List<GeoPoint>? routePoints = _route,
  DateTime? now,
  DateTime? lastCalculatedAt,
  bool userRequested = false,
}) {
  return const RouteRecalculator().evaluate(
    currentOrigin: origin,
    routeOrigin: routeOrigin,
    targetKey: targetKey,
    routeTargetKey: routeTargetKey,
    profileKey: profileKey,
    routeProfileKey: routeProfileKey,
    routePoints: routePoints,
    now: now ?? _t0.add(const Duration(minutes: 5)),
    lastCalculatedAt: lastCalculatedAt ?? _t0,
    userRequested: userRequested,
  );
}

void main() {
  group('RouteRecalculator initial route', () {
    test('calculates when no route exists', () {
      final decision = _evaluate(
        origin: const GeoPoint(-6.20, 106.80),
        routePoints: null,
        routeTargetKey: null,
        routeProfileKey: null,
      );

      expect(decision.shouldRecalculate, isTrue);
      expect(decision.reason, RouteRecalcReason.initial);
    });

    test('calculates when the stored polyline is too short', () {
      final decision = _evaluate(
        origin: const GeoPoint(-6.20, 106.80),
        routePoints: const [GeoPoint(-6.20, 106.80)],
      );

      expect(decision.reason, RouteRecalcReason.initial);
    });
  });

  group('RouteRecalculator invalidation', () {
    test('recalculates when the navigation target changed', () {
      final decision = _evaluate(
        origin: const GeoPoint(-6.20, 106.80),
        targetKey: 'destination:-6.21,106.81',
      );

      expect(decision.shouldRecalculate, isTrue);
      expect(decision.reason, RouteRecalcReason.targetChanged);
    });

    test('recalculates when the vehicle profile changed', () {
      final decision = _evaluate(
        origin: const GeoPoint(-6.20, 106.80),
        profileKey: 'truck',
      );

      expect(decision.shouldRecalculate, isTrue);
      expect(decision.reason, RouteRecalcReason.routeProfileChanged);
    });

    test('an explicit user request always recalculates', () {
      final decision = _evaluate(
        origin: const GeoPoint(-6.195, 106.80),
        now: _t0.add(const Duration(seconds: 1)),
        userRequested: true,
      );

      expect(decision.shouldRecalculate, isTrue);
      expect(decision.reason, RouteRecalcReason.userRequest);
    });
  });

  group('RouteRecalculator throttling', () {
    test('does not recalculate inside the minimum interval', () {
      final decision = _evaluate(
        origin: const GeoPoint(-6.195, 106.80),
        now: _t0.add(const Duration(seconds: 10)),
      );

      expect(decision.shouldRecalculate, isFalse);
      expect(decision.reason, isNull);
    });

    test('does not recalculate when the driver barely moved', () {
      // ~11 m north after the interval has elapsed.
      final decision = _evaluate(origin: const GeoPoint(-6.1999, 106.80));

      expect(decision.shouldRecalculate, isFalse);
    });

    test('does not recalculate while the driver is still on the route', () {
      final decision = _evaluate(origin: const GeoPoint(-6.196, 106.80));

      expect(decision.shouldRecalculate, isFalse);
    });
  });

  group('RouteRecalculator deviation', () {
    test('recalculates after a significant deviation and movement', () {
      // ~1.1 km east of the route.
      final decision = _evaluate(origin: const GeoPoint(-6.196, 106.81));

      expect(decision.shouldRecalculate, isTrue);
      expect(decision.reason, RouteRecalcReason.deviation);
    });

    test('honors a custom deviation threshold', () {
      const recalculator = RouteRecalculator(deviationThresholdMeters: 5000);

      final decision = recalculator.evaluate(
        currentOrigin: const GeoPoint(-6.196, 106.81),
        routeOrigin: const GeoPoint(-6.20, 106.80),
        targetKey: 'pickup:-6.19,106.80',
        routeTargetKey: 'pickup:-6.19,106.80',
        profileKey: 'motorcycle',
        routeProfileKey: 'motorcycle',
        routePoints: _route,
        now: _t0.add(const Duration(minutes: 5)),
        lastCalculatedAt: _t0,
      );

      expect(decision.shouldRecalculate, isFalse);
    });

    test('honors a custom minimum origin movement', () {
      const recalculator = RouteRecalculator(minimumOriginMovementMeters: 5000);

      final decision = recalculator.evaluate(
        currentOrigin: const GeoPoint(-6.196, 106.81),
        routeOrigin: const GeoPoint(-6.20, 106.80),
        targetKey: 'pickup:-6.19,106.80',
        routeTargetKey: 'pickup:-6.19,106.80',
        profileKey: 'motorcycle',
        routeProfileKey: 'motorcycle',
        routePoints: _route,
        now: _t0.add(const Duration(minutes: 5)),
        lastCalculatedAt: _t0,
      );

      expect(decision.shouldRecalculate, isFalse);
    });
  });
}
