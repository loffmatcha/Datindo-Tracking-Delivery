import 'dart:math' as math;

import 'geo_point.dart';

const double _earthRadiusMeters = 6371000.0;
const double _metersPerDegreeLatitude = 111320.0;

/// Great-circle distance in meters.
double distanceMeters(GeoPoint a, GeoPoint b) {
  final lat1 = a.latitude * math.pi / 180.0;
  final lat2 = b.latitude * math.pi / 180.0;
  final dLat = lat2 - lat1;
  final dLon = (b.longitude - a.longitude) * math.pi / 180.0;

  final h =
      math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1) * math.cos(lat2) * math.sin(dLon / 2) * math.sin(dLon / 2);
  return 2 * _earthRadiusMeters * math.asin(math.min(1.0, math.sqrt(h)));
}

/// Approximate distance from [point] to the nearest segment of [polyline].
///
/// The route polyline is projected into a local tangent plane, which is
/// accurate enough at navigation scale (tens of kilometers) and keeps the
/// deviation rule independent of the map renderer.
double distanceToPolylineMeters(GeoPoint point, List<GeoPoint> polyline) {
  if (polyline.isEmpty) return double.infinity;
  if (polyline.length == 1) return distanceMeters(point, polyline.first);

  final latitudeRadians = point.latitude * math.pi / 180.0;
  final metersPerDegreeLongitude =
      _metersPerDegreeLatitude *
      math.cos(latitudeRadians).abs().clamp(0.01, 1.0);

  double x(GeoPoint p) =>
      (p.longitude - point.longitude) * metersPerDegreeLongitude;
  double y(GeoPoint p) =>
      (p.latitude - point.latitude) * _metersPerDegreeLatitude;

  var best = double.infinity;

  for (var i = 0; i < polyline.length - 1; i++) {
    final ax = x(polyline[i]);
    final ay = y(polyline[i]);
    final bx = x(polyline[i + 1]);
    final by = y(polyline[i + 1]);

    final dx = bx - ax;
    final dy = by - ay;
    final lengthSquared = dx * dx + dy * dy;

    var t = 0.0;
    if (lengthSquared > 0) {
      // The query point is the origin (0, 0).
      t = ((-ax * dx) + (-ay * dy)) / lengthSquared;
      t = t.clamp(0.0, 1.0);
    }

    final px = ax + dx * t;
    final py = ay + dy * t;
    final distance = math.sqrt(px * px + py * py);
    if (distance < best) best = distance;
  }

  return best;
}
