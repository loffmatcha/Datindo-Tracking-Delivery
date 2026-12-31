import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:dispatch_tracking/core/geo/geo_point.dart';
import 'package:dispatch_tracking/core/services/routing_service.dart';
import 'package:dispatch_tracking/features/navigation/domain/route_profile.dart';
import 'package:dispatch_tracking/features/navigation/domain/route_result.dart';

const String _apiKey = 'test-routing-key';
const String _endpoint = 'https://example.test/v1/routing';

const GeoPoint _origin = GeoPoint(-6.2, 106.8);
const GeoPoint _destination = GeoPoint(-6.21, 106.81);

Map<String, dynamic> _feature({
  String geometryType = 'LineString',
  dynamic coordinates = const [
    [106.8, -6.2],
    [106.805, -6.205],
    [106.81, -6.21],
  ],
  double? distance = 1234.5,
  double? time = 90.0,
  String? units,
  List<Map<String, dynamic>>? legs,
}) {
  final properties = <String, dynamic>{};
  if (distance != null) properties['distance'] = distance;
  if (time != null) properties['time'] = time;
  if (units != null) properties['distance_units'] = units;
  if (legs != null) properties['legs'] = legs;

  return <String, dynamic>{
    'type': 'Feature',
    'properties': properties,
    'geometry': <String, dynamic>{
      'type': geometryType,
      'coordinates': coordinates,
    },
  };
}

String _body(List<Map<String, dynamic>> features) {
  return jsonEncode(<String, dynamic>{
    'type': 'FeatureCollection',
    'features': features,
  });
}

RoutingService _service(MockClient client, {String apiKey = _apiKey}) {
  return RoutingService(
    apiKey: apiKey,
    httpClient: client,
    endpoint: Uri.parse(_endpoint),
  );
}

Future<RouteResult> _route(RoutingService service) {
  return service.route(
    origin: _origin,
    destination: _destination,
    profile: RouteProfile.car,
  );
}

void main() {
  group('RoutingService request', () {
    test('uses documented waypoints, mode, format and units', () async {
      late Uri requested;
      final client = MockClient((request) async {
        requested = request.url;
        return http.Response(_body([_feature()]), 200);
      });

      await _callRoute(client, RouteProfile.motorcycle);

      expect(requested.queryParameters['waypoints'], '-6.2,106.8|-6.21,106.81');
      expect(requested.queryParameters['mode'], 'motorcycle');
      expect(requested.queryParameters['format'], 'geojson');
      expect(requested.queryParameters['units'], 'metric');
      expect(requested.queryParameters['apiKey'], _apiKey);
    });

    test('maps every supported vehicle profile to its API mode', () async {
      const expected = <RouteProfile, String>{
        RouteProfile.motorcycle: 'motorcycle',
        RouteProfile.car: 'drive',
        RouteProfile.lightTruck: 'light_truck',
        RouteProfile.truck: 'truck',
      };

      for (final entry in expected.entries) {
        late String mode;
        final client = MockClient((request) async {
          mode = request.url.queryParameters['mode'] ?? '';
          return http.Response(_body([_feature()]), 200);
        });

        await _callRoute(client, entry.key);

        expect(mode, entry.value);
      }
    });

    test('does not send a traffic model or turn-by-turn option', () async {
      late Uri requested;
      final client = MockClient((request) async {
        requested = request.url;
        return http.Response(_body([_feature()]), 200);
      });

      await _route(_service(client));

      expect(requested.queryParameters.containsKey('traffic'), isFalse);
      expect(requested.queryParameters.containsKey('instructions'), isFalse);
      expect(requested.queryParameters.containsKey('details'), isFalse);
    });

    test('rejects invalid coordinates without calling the network', () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        return http.Response(_body([_feature()]), 200);
      });

      final result = await _service(client).route(
        origin: const GeoPoint(100, 106.8),
        destination: _destination,
        profile: RouteProfile.car,
      );

      expect(result.status, RoutingStatus.invalidResponse);
      expect(calls, 0);
    });

    test('reports a missing key without calling the network', () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        return http.Response(_body([_feature()]), 200);
      });

      final result = await _service(client, apiKey: '').route(
        origin: _origin,
        destination: _destination,
        profile: RouteProfile.car,
      );

      expect(result.status, RoutingStatus.notConfigured);
      expect(calls, 0);
    });
  });

  group('RoutingService parsing', () {
    test('parses a LineString with distance and duration', () async {
      final client = MockClient(
        (request) async => http.Response(_body([_feature()]), 200),
      );

      final result = await _route(_service(client));

      expect(result.isSuccess, isTrue);
      final route = result.route!;
      expect(route.points.length, 3);
      expect(route.points.first, _origin);
      expect(route.points.last, _destination);
      expect(route.distanceMeters, closeTo(1234.5, 0.001));
      expect(route.duration, const Duration(seconds: 90));
      expect(route.profile, RouteProfile.car);
      expect(route.isValid, isTrue);
    });

    test('flattens a MultiLineString in order', () async {
      final client = MockClient(
        (request) async => http.Response(
          _body([
            _feature(
              geometryType: 'MultiLineString',
              coordinates: const [
                [
                  [106.8, -6.2],
                  [106.805, -6.205],
                ],
                [
                  [106.8075, -6.2075],
                  [106.81, -6.21],
                ],
              ],
            ),
          ]),
          200,
        ),
      );

      final result = await _route(_service(client));

      expect(result.isSuccess, isTrue);
      expect(result.route!.points.length, 4);
      expect(result.route!.points.last, _destination);
    });

    test('drops consecutive duplicate coordinates', () async {
      final client = MockClient(
        (request) async => http.Response(
          _body([
            _feature(
              coordinates: const [
                [106.8, -6.2],
                [106.8, -6.2],
                [106.81, -6.21],
              ],
            ),
          ]),
          200,
        ),
      );

      final result = await _route(_service(client));

      expect(result.isSuccess, isTrue);
      expect(result.route!.points.length, 2);
    });

    test('falls back to summing leg distance and time', () async {
      final client = MockClient(
        (request) async => http.Response(
          _body([
            _feature(
              distance: null,
              time: null,
              legs: const [
                {'distance': 1000.0, 'time': 60.0},
                {'distance': 250.0, 'time': 30.0},
              ],
            ),
          ]),
          200,
        ),
      );

      final result = await _route(_service(client));

      expect(result.isSuccess, isTrue);
      expect(result.route!.distanceMeters, closeTo(1250, 0.001));
      expect(result.route!.duration, const Duration(seconds: 90));
    });

    test(
      'converts miles to meters when the API reports imperial units',
      () async {
        final client = MockClient(
          (request) async => http.Response(
            _body([_feature(distance: 1.0, units: 'miles')]),
            200,
          ),
        );

        final result = await _route(_service(client));

        expect(result.isSuccess, isTrue);
        expect(result.route!.distanceMeters, closeTo(1609.344, 0.001));
      },
    );

    test('rejects a route without usable geometry', () async {
      final client = MockClient(
        (request) async => http.Response(
          _body([
            _feature(
              coordinates: const [
                [106.8, -6.2],
              ],
            ),
          ]),
          200,
        ),
      );

      final result = await _route(_service(client));

      expect(result.status, RoutingStatus.invalidResponse);
    });

    test('rejects a malformed coordinate pair', () async {
      final client = MockClient(
        (request) async => http.Response(
          _body([
            _feature(
              coordinates: const [
                [106.8, -6.2],
                ['not-a-number', -6.21],
              ],
            ),
          ]),
          200,
        ),
      );

      final result = await _route(_service(client));

      expect(result.status, RoutingStatus.invalidResponse);
    });

    test('rejects missing distance or duration', () async {
      final client = MockClient(
        (request) async =>
            http.Response(_body([_feature(distance: null)]), 200),
      );

      final result = await _route(_service(client));

      expect(result.status, RoutingStatus.invalidResponse);
    });

    test('treats an empty feature list as no route', () async {
      final client = MockClient(
        (request) async => http.Response(_body(const []), 200),
      );

      final result = await _route(_service(client));

      expect(result.status, RoutingStatus.noRoute);
    });
  });

  group('RoutingService errors', () {
    test('maps unknown geometry types to invalidResponse', () async {
      final client = MockClient(
        (request) async =>
            http.Response(_body([_feature(geometryType: 'Point')]), 200),
      );

      final result = await _route(_service(client));

      expect(result.status, RoutingStatus.invalidResponse);
    });

    test('maps malformed JSON to invalidResponse', () async {
      final client = MockClient(
        (request) async => http.Response('<html>gateway</html>', 200),
      );

      final result = await _route(_service(client));

      expect(result.status, RoutingStatus.invalidResponse);
    });

    test('maps auth, quota, bad request and server failures', () async {
      const expected = <int, RoutingStatus>{
        401: RoutingStatus.unauthorized,
        403: RoutingStatus.unauthorized,
        429: RoutingStatus.quotaExceeded,
        400: RoutingStatus.noRoute,
        422: RoutingStatus.noRoute,
        500: RoutingStatus.serverError,
        418: RoutingStatus.networkError,
      };

      for (final entry in expected.entries) {
        final client = MockClient(
          (request) async => http.Response('{}', entry.key),
        );

        final result = await _route(_service(client));

        expect(result.status, entry.value, reason: 'status ${entry.key}');
      }
    });

    test('maps a transport exception to networkError', () async {
      final client = MockClient(
        (request) async => throw http.ClientException('offline'),
      );

      final result = await _route(_service(client));

      expect(result.status, RoutingStatus.networkError);
    });

    test('error messages never echo the API key', () async {
      final client = MockClient(
        (request) async => throw http.ClientException('failed ${request.url}'),
      );

      final result = await _route(_service(client));

      expect(result.message, isNotNull);
      expect(result.message, isNot(contains(_apiKey)));
    });
  });
}

Future<RouteResult> _callRoute(MockClient client, RouteProfile profile) {
  return _service(client)
      .route(origin: _origin, destination: _destination, profile: profile);
}
