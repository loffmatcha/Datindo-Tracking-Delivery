import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'package:dispatch_tracking/core/config/geoapify_api.dart';
import 'package:dispatch_tracking/core/geo/geo_point.dart';
import 'package:dispatch_tracking/features/navigation/domain/navigation_gateways.dart';
import 'package:dispatch_tracking/features/navigation/domain/navigation_route.dart';
import 'package:dispatch_tracking/features/navigation/domain/route_profile.dart';
import 'package:dispatch_tracking/features/navigation/domain/route_result.dart';

/// Geoapify Routing client.
///
/// Only the documented route request is used: two waypoints, a vehicle mode,
/// GeoJSON output, and metric units. No traffic model or paid detail option is
/// requested, so the app never claims live traffic or turn-by-turn guidance.
class RoutingService implements RoutingGateway {
  RoutingService({
    required String apiKey,
    http.Client? httpClient,
    Uri? endpoint,
    Duration timeout = GeoapifyApi.routingTimeout,
  }) : _apiKey = apiKey.trim(),
       _httpClient = httpClient ?? http.Client(),
       _endpoint = endpoint ?? Uri.parse(GeoapifyApi.routingEndpoint),
       _timeout = timeout;

  final String _apiKey;
  final http.Client _httpClient;
  final Uri _endpoint;
  final Duration _timeout;

  @override
  Future<RouteResult> route({
    required GeoPoint origin,
    required GeoPoint destination,
    required RouteProfile profile,
  }) async {
    if (!origin.isValid || !destination.isValid) {
      return RouteResult.invalidResponse();
    }
    if (_apiKey.isEmpty) return RouteResult.notConfigured();

    final waypoints =
        '${origin.latitude},${origin.longitude}'
        '|${destination.latitude},${destination.longitude}';
    final uri = _endpoint.replace(
      queryParameters: <String, String>{
        'waypoints': waypoints,
        'mode': profile.apiValue,
        'format': 'geojson',
        'units': 'metric',
        'apiKey': _apiKey,
      },
    );

    try {
      final response = await _httpClient.get(uri).timeout(_timeout);
      return _parseResponse(response, profile);
    } on TimeoutException {
      return RouteResult.networkError();
    } on http.ClientException {
      return RouteResult.networkError();
    } catch (_) {
      // Never include the request URI in an error: it carries the API key.
      return RouteResult.networkError();
    }
  }

  RouteResult _parseResponse(http.Response response, RouteProfile profile) {
    switch (response.statusCode) {
      case 200:
        break;
      case 401:
      case 403:
        return RouteResult.unauthorized();
      case 429:
        return RouteResult.quotaExceeded();
      case 400:
      case 422:
        return RouteResult.noRoute();
      default:
        return response.statusCode >= 500
            ? RouteResult.serverError()
            : RouteResult.networkError();
    }

    dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } catch (_) {
      return RouteResult.invalidResponse();
    }

    if (decoded is! Map) return RouteResult.invalidResponse();
    final features = decoded['features'];
    if (features is! List) return RouteResult.invalidResponse();
    if (features.isEmpty) return RouteResult.noRoute();

    final feature = features.first;
    if (feature is! Map) return RouteResult.invalidResponse();

    final geometry = feature['geometry'];
    if (geometry is! Map) return RouteResult.invalidResponse();

    final points = <GeoPoint>[];
    var malformed = false;

    void addLine(dynamic line) {
      if (line is! List) {
        malformed = true;
        return;
      }
      for (final coordinate in line) {
        if (coordinate is! List || coordinate.length < 2) {
          malformed = true;
          continue;
        }
        final point = GeoPoint.tryParse(coordinate[1], coordinate[0]);
        if (point == null) {
          malformed = true;
          continue;
        }
        if (points.isNotEmpty && points.last == point) continue;
        points.add(point);
      }
    }

    final coordinates = geometry['coordinates'];
    final geometryType = geometry['type'];
    if (geometryType == 'LineString') {
      addLine(coordinates);
    } else if (geometryType == 'MultiLineString' && coordinates is List) {
      for (final line in coordinates) {
        addLine(line);
      }
    } else {
      return RouteResult.invalidResponse();
    }

    if (malformed) return RouteResult.invalidResponse();

    final properties = feature['properties'];
    if (properties is! Map) return RouteResult.invalidResponse();

    var distance = _asDouble(properties['distance']);
    var durationSeconds = _asDouble(properties['time']);

    if (distance == null || durationSeconds == null) {
      final legs = properties['legs'];
      if (legs is List) {
        distance ??= _sumLegValue(legs, 'distance');
        durationSeconds ??= _sumLegValue(legs, 'time');
      }
    }

    if (distance == null ||
        durationSeconds == null ||
        !distance.isFinite ||
        !durationSeconds.isFinite ||
        distance < 0 ||
        durationSeconds < 0) {
      return RouteResult.invalidResponse();
    }

    final units = properties['distance_units'];
    if (units is String && units.toLowerCase().startsWith('mile')) {
      distance *= 1609.344;
    }

    final route = NavigationRoute(
      points: points,
      distanceMeters: distance,
      duration: Duration(milliseconds: (durationSeconds * 1000).round()),
      profile: profile,
      calculatedAt: DateTime.now(),
    );
    if (!route.isValid) return RouteResult.invalidResponse();

    return RouteResult.success(route);
  }

  static double? _asDouble(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '');
  }

  static double? _sumLegValue(List<dynamic> legs, String key) {
    var total = 0.0;
    var found = false;
    for (final leg in legs) {
      if (leg is! Map) return null;
      final value = _asDouble(leg[key]);
      if (value == null) return null;
      total += value;
      found = true;
    }
    return found ? total : null;
  }
}
