import 'package:dispatch_tracking/core/geo/geo_point.dart';

import 'geocode_result.dart';
import 'route_profile.dart';
import 'route_result.dart';

/// Address lookup boundary so navigation state can be tested without HTTP.
abstract class GeocodingGateway {
  Future<GeocodeResult> geocode(String address, {bool forceRefresh = false});
}

/// Route calculation boundary so navigation state can be tested without HTTP.
abstract class RoutingGateway {
  Future<RouteResult> route({
    required GeoPoint origin,
    required GeoPoint destination,
    required RouteProfile profile,
  });
}
