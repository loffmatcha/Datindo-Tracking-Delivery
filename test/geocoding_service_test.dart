import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:dispatch_tracking/core/services/geocoding_service.dart';
import 'package:dispatch_tracking/features/navigation/domain/geocode_result.dart';

const String _apiKey = 'test-geocoding-key';
const String _endpoint = 'https://example.test/v1/geocode/search';

Map<String, dynamic> _placeJson({
  double? lat = -6.2,
  double? lon = 106.8,
  double confidence = 0.98,
  String formatted = 'Jl. Merdeka No. 1, Jakarta',
  String matchType = 'full_match',
}) {
  return <String, dynamic>{
    'lat': lat,
    'lon': lon,
    'formatted': formatted,
    'result_type': 'building',
    'country_code': 'id',
    'rank': <String, dynamic>{
      'confidence': confidence,
      'match_type': matchType,
    },
  };
}

String _body(List<Map<String, dynamic>> results) {
  return jsonEncode(<String, dynamic>{'results': results});
}

GeocodingService _service(
  MockClient client, {
  String apiKey = _apiKey,
  double reliableConfidence = 0.8,
  double minimumConfidence = 0.4,
}) {
  return GeocodingService(
    apiKey: apiKey,
    httpClient: client,
    endpoint: Uri.parse(_endpoint),
    reliableConfidence: reliableConfidence,
    minimumConfidence: minimumConfidence,
  );
}

void main() {
  group('GeocodingService request', () {
    test('sends the documented query parameters', () async {
      late Uri requested;
      final client = MockClient((request) async {
        requested = request.url;
        return http.Response(_body([_placeJson()]), 200);
      });

      final result = await _service(client).geocode('  Jl.  Merdeka  ');

      expect(result.status, GeocodeStatus.success);
      expect(requested.queryParameters['text'], 'Jl. Merdeka');
      expect(requested.queryParameters['format'], 'json');
      expect(requested.queryParameters['lang'], 'id');
      expect(requested.queryParameters['limit'], '3');
      expect(requested.queryParameters['apiKey'], _apiKey);
    });

    test(
      'normalizes whitespace in the query but keeps the full address',
      () async {
        late String text;
        final client = MockClient((request) async {
          text = request.url.queryParameters['text'] ?? '';
          return http.Response(_body([_placeJson()]), 200);
        });

        await _service(client).geocode('Jl.\tSudirman\n   Kav. 10');

        expect(text, 'Jl. Sudirman Kav. 10');
      },
    );

    test(
      'never sends a request for an address shorter than 3 characters',
      () async {
        var calls = 0;
        final client = MockClient((request) async {
          calls++;
          return http.Response(_body([_placeJson()]), 200);
        });

        final result = await _service(client).geocode('ab');

        expect(result.status, GeocodeStatus.invalidAddress);
        expect(calls, 0);
      },
    );

    test('reports a missing key without calling the network', () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        return http.Response(_body([_placeJson()]), 200);
      });

      final result = await _service(
        client,
        apiKey: '   ',
      ).geocode('Jl. Merdeka No. 1');

      expect(result.status, GeocodeStatus.notConfigured);
      expect(result.place, isNull);
      expect(calls, 0);
    });
  });

  group('GeocodingService parsing', () {
    test('maps a high-confidence result to success', () async {
      final client = MockClient(
        (request) async => http.Response(_body([_placeJson()]), 200),
      );

      final result = await _service(client).geocode('Jl. Merdeka No. 1');

      expect(result.status, GeocodeStatus.success);
      expect(result.hasUsablePlace, isTrue);
      expect(result.place!.point.latitude, -6.2);
      expect(result.place!.point.longitude, 106.8);
      expect(result.place!.formattedAddress, 'Jl. Merdeka No. 1, Jakarta');
      expect(result.place!.confidence, closeTo(0.98, 0.0001));
      expect(result.place!.matchType, 'full_match');
      expect(result.place!.countryCode, 'id');
    });

    test('returns ambiguous candidates between the two thresholds', () async {
      final client = MockClient(
        (request) async => http.Response(
          _body([
            _placeJson(confidence: 0.6, formatted: 'Jl. Merdeka'),
            _placeJson(
              lat: -6.3,
              lon: 106.9,
              confidence: 0.5,
              formatted: 'Jl. Merdeka Barat',
            ),
          ]),
          200,
        ),
      );

      final result = await _service(client).geocode('Jl. Merdeka');

      expect(result.status, GeocodeStatus.ambiguous);
      expect(result.needsConfirmation, isTrue);
      expect(result.hasUsablePlace, isFalse);
      expect(result.candidates.length, 2);
      expect(result.candidates[1].formattedAddress, 'Jl. Merdeka Barat');
      expect(result.message, isNotNull);
    });

    test('rejects results below the minimum confidence', () async {
      final client = MockClient(
        (request) async =>
            http.Response(_body([_placeJson(confidence: 0.2)]), 200),
      );

      final result = await _service(client).geocode('Jl. Merdeka');

      expect(result.status, GeocodeStatus.notFound);
      expect(result.place, isNull);
      expect(result.hasUsablePlace, isFalse);
    });

    test('treats an empty result list as not found', () async {
      final client = MockClient(
        (request) async => http.Response(_body(const []), 200),
      );

      final result = await _service(client).geocode('Alamat tidak ada');

      expect(result.status, GeocodeStatus.notFound);
      expect(result.place, isNull);
    });

    test('rejects out-of-range coordinates instead of trusting them', () async {
      final client = MockClient(
        (request) async =>
            http.Response(_body([_placeJson(lat: 123.0, lon: 106.8)]), 200),
      );

      final result = await _service(client).geocode('Jl. Merdeka');

      expect(result.status, GeocodeStatus.invalidResponse);
      expect(result.place, isNull);
    });

    test('rejects a result without latitude or longitude', () async {
      final client = MockClient(
        (request) async => http.Response(_body([_placeJson(lat: null)]), 200),
      );

      final result = await _service(client).geocode('Jl. Merdeka');

      expect(result.status, GeocodeStatus.invalidResponse);
    });

    test('falls back to address lines when formatted is missing', () async {
      final json = _placeJson()..remove('formatted');
      json['address_line1'] = 'Jl. Merdeka No. 1';
      json['address_line2'] = 'Jakarta Pusat';

      final client = MockClient(
        (request) async => http.Response(_body([json]), 200),
      );

      final result = await _service(client).geocode('Jl. Merdeka');

      expect(
        result.place!.formattedAddress,
        'Jl. Merdeka No. 1, Jakarta Pusat',
      );
    });
  });

  group('GeocodingService errors', () {
    test('maps malformed JSON to invalidResponse', () async {
      final client = MockClient(
        (request) async => http.Response('not json', 200),
      );

      final result = await _service(client).geocode('Jl. Merdeka');

      expect(result.status, GeocodeStatus.invalidResponse);
    });

    test('maps missing results array to invalidResponse', () async {
      final client = MockClient(
        (request) async => http.Response(jsonEncode({'foo': 'bar'}), 200),
      );

      final result = await _service(client).geocode('Jl. Merdeka');

      expect(result.status, GeocodeStatus.invalidResponse);
    });

    test('maps 401 and 403 to unauthorized', () async {
      for (final status in [401, 403]) {
        final client = MockClient(
          (request) async => http.Response('{}', status),
        );

        final result = await _service(client).geocode('Jl. Merdeka');

        expect(result.status, GeocodeStatus.unauthorized);
      }
    });

    test('maps 429 to quotaExceeded', () async {
      final client = MockClient((request) async => http.Response('{}', 429));

      final result = await _service(client).geocode('Jl. Merdeka');

      expect(result.status, GeocodeStatus.quotaExceeded);
    });

    test('maps 5xx to serverError and other 4xx to networkError', () async {
      final server = MockClient((request) async => http.Response('{}', 500));
      final clientError = MockClient(
        (request) async => http.Response('{}', 418),
      );

      expect(
        (await _service(server).geocode('Jl. Merdeka')).status,
        GeocodeStatus.serverError,
      );
      expect(
        (await _service(clientError).geocode('Jl. Merdeka')).status,
        GeocodeStatus.networkError,
      );
    });

    test('maps a transport exception to networkError', () async {
      final client = MockClient(
        (request) async => throw http.ClientException('offline'),
      );

      final result = await _service(client).geocode('Jl. Merdeka');

      expect(result.status, GeocodeStatus.networkError);
    });

    test('error messages never echo the API key', () async {
      final client = MockClient(
        (request) async => throw http.ClientException('failed ${request.url}'),
      );

      final result = await _service(client).geocode('Jl. Merdeka');

      expect(result.message, isNotNull);
      expect(result.message, isNot(contains(_apiKey)));
    });
  });

  group('GeocodingService cache', () {
    test('caches successful answers by normalized address', () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        return http.Response(_body([_placeJson()]), 200);
      });
      final service = _service(client);

      await service.geocode('Jl. Merdeka No. 1');
      await service.geocode('  jl. merdeka   no. 1  ');

      expect(calls, 1);
      expect(service.cacheSize, 1);
    });

    test('forceRefresh bypasses the cache', () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        return http.Response(_body([_placeJson()]), 200);
      });
      final service = _service(client);

      await service.geocode('Jl. Merdeka No. 1');
      await service.geocode('Jl. Merdeka No. 1', forceRefresh: true);

      expect(calls, 2);
    });

    test('does not cache transport failures', () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        throw http.ClientException('offline');
      });
      final service = _service(client);

      await service.geocode('Jl. Merdeka No. 1');
      await service.geocode('Jl. Merdeka No. 1');

      expect(calls, 2);
      expect(service.cacheSize, 0);
    });

    test('caches a not-found answer so Realtime echoes stay cheap', () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        return http.Response(_body(const []), 200);
      });
      final service = _service(client);

      await service.geocode('Jl. Tidak Ada');
      await service.geocode('Jl. Tidak Ada');

      expect(calls, 1);
    });
  });
}
