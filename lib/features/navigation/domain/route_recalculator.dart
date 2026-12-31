import 'package:dispatch_tracking/core/geo/geo_point.dart';
import 'package:dispatch_tracking/core/geo/geo_math.dart';

enum RouteRecalcReason {
  initial,
  targetChanged,
  routeProfileChanged,
  deviation,
  userRequest,
}

class RouteRecalcDecision {
  const RouteRecalcDecision._(this.shouldRecalculate, this.reason);

  const RouteRecalcDecision.recalculate(RouteRecalcReason reason)
    : this._(true, reason);

  static const RouteRecalcDecision none = RouteRecalcDecision._(false, null);

  final bool shouldRecalculate;
  final RouteRecalcReason? reason;
}

/// Decides when a GPS update is allowed to spend a routing request.
///
/// Automatic recalculation happens only for a first route, a changed target or
/// vehicle profile, or a significant deviation after the minimum interval and
/// minimum movement. Everything else is an explicit user request.
class RouteRecalculator {
  const RouteRecalculator({
    this.deviationThresholdMeters = 150.0,
    this.minimumOriginMovementMeters = 75.0,
    this.minimumInterval = const Duration(seconds: 20),
  });

  final double deviationThresholdMeters;
  final double minimumOriginMovementMeters;
  final Duration minimumInterval;

  RouteRecalcDecision evaluate({
    required GeoPoint currentOrigin,
    required GeoPoint? routeOrigin,
    required String targetKey,
    required String? routeTargetKey,
    required String profileKey,
    required String? routeProfileKey,
    required List<GeoPoint>? routePoints,
    required DateTime now,
    required DateTime? lastCalculatedAt,
    bool userRequested = false,
  }) {
    if (userRequested) {
      return const RouteRecalcDecision.recalculate(
        RouteRecalcReason.userRequest,
      );
    }

    if (routePoints == null ||
        routePoints.length < 2 ||
        routeTargetKey == null ||
        routeProfileKey == null) {
      return const RouteRecalcDecision.recalculate(RouteRecalcReason.initial);
    }

    if (targetKey != routeTargetKey) {
      return const RouteRecalcDecision.recalculate(
        RouteRecalcReason.targetChanged,
      );
    }

    if (profileKey != routeProfileKey) {
      return const RouteRecalcDecision.recalculate(
        RouteRecalcReason.routeProfileChanged,
      );
    }

    if (lastCalculatedAt != null &&
        now.difference(lastCalculatedAt) < minimumInterval) {
      return RouteRecalcDecision.none;
    }

    if (routeOrigin != null &&
        distanceMeters(routeOrigin, currentOrigin) <
            minimumOriginMovementMeters) {
      return RouteRecalcDecision.none;
    }

    if (distanceToPolylineMeters(currentOrigin, routePoints) >=
        deviationThresholdMeters) {
      return const RouteRecalcDecision.recalculate(RouteRecalcReason.deviation);
    }

    return RouteRecalcDecision.none;
  }
}
