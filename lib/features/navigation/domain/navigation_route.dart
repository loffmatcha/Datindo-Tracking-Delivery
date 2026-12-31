import 'package:dispatch_tracking/core/geo/geo_point.dart';

import 'route_profile.dart';

/// A calculated route, flattened to one ordered polyline for map rendering.
class NavigationRoute {
  const NavigationRoute({
    required this.points,
    required this.distanceMeters,
    required this.duration,
    required this.profile,
    required this.calculatedAt,
  });

  final List<GeoPoint> points;
  final double distanceMeters;
  final Duration duration;
  final RouteProfile profile;
  final DateTime calculatedAt;

  bool get isValid =>
      points.length >= 2 &&
      distanceMeters.isFinite &&
      distanceMeters >= 0 &&
      duration.inSeconds >= 0;

  /// GeoJSON FeatureCollection for a MapLibre line source.
  Map<String, dynamic> toGeoJson() {
    return <String, dynamic>{
      'type': 'FeatureCollection',
      'features': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'Feature',
          'properties': <String, dynamic>{
            'distance': distanceMeters,
            'time': duration.inSeconds,
            'profile': profile.apiValue,
          },
          'geometry': <String, dynamic>{
            'type': 'LineString',
            'coordinates': points
                .map((point) => <double>[point.longitude, point.latitude])
                .toList(),
          },
        },
      ],
    };
  }
}
