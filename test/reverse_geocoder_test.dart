import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:dispatch_tracking/features/evidence/data/reverse_geocoder.dart';

class _FakeReverseGeocoder implements ReverseGeocoder {
  _FakeReverseGeocoder(this.results);

  final List<String?> results;
  int calls = 0;
  final List<({double lat, double lng})> coordinates = [];

  @override
  Future<String?> reverse(double latitude, double longitude) async {
    calls++;
    coordinates.add((lat: latitude, lng: longitude));
    if (results.isEmpty) return null;
    return results.removeAt(0);
  }
}

void main() {
  group('GeoapifyReverseGeocoder', () {
    test('parses a reverse-geocoding result', () async {
      final client = MockClient((request) async {
        expect(request.url.queryParameters['lat'], '-6.200000');
        expect(request.url.queryParameters['lon'], '106.800000');
        return http.Response(
          jsonEncode({
            'results': [
              {
                'lat': -6.2,
                'lon': 106.8,
                'formatted': 'Jl. Test No. 1, Jakarta',
              },
            ],
          }),
          200,
        );
      });

      final geocoder = GeoapifyReverseGeocoder(
        apiKey: 'test-key',
        httpClient: client,
        endpoint: Uri.parse('https://example.test/reverse'),
      );

      expect(await geocoder.reverse(-6.2, 106.8), 'Jl. Test No. 1, Jakarta');
    });

    test('requests street-level anchor and accepts a nearby house number', (
      ) async {
      final client = MockClient((request) async {
        final type = request.url.queryParameters['type'];
        if (type == 'street') {
          expect(request.url.queryParameters['limit'], '1');
          return http.Response(
            jsonEncode({
              'results': [
                {
                  'lat': -6.235537,
                  'lon': 106.62144,
                  'distance': 1.0,
                  'result_type': 'street',
                  'street': 'Jl. Danau Kelapa Dua Raya',
                  'formatted':
                      'Jl. Danau Kelapa Dua Raya, Depok, Jawa Barat, Indonesia',
                  'address_line2':
                      'Jl. Danau Kelapa Dua Raya, Depok, Jawa Barat, '
                      'Indonesia',
                },
              ],
            }),
            200,
          );
        }
        expect(type, isNull);
        expect(request.url.queryParameters['limit'], '5');
        return http.Response(
          jsonEncode({
            'results': [
              {
                'lat': -6.235537,
                'lon': 106.62144,
                'distance': 3.0,
                'name': 'Masjid Jami Baiturohim',
                'result_type': 'amenity',
                'street': 'Jl. Danau Kelapa Dua Raya',
                'housenumber': '19',
                'formatted':
                    'Masjid Jami Baiturohim, Jl. Danau Kelapa Dua Raya, '
                    'Depok, Jawa Barat, Indonesia',
                'address_line1': 'Masjid Jami Baiturohim',
                'address_line2':
                    'Jl. Danau Kelapa Dua Raya 19, Depok, Jawa Barat, '
                    'Indonesia',
              },
            ],
          }),
          200,
        );
      });

      final geocoder = GeoapifyReverseGeocoder(
        apiKey: 'test-key',
        httpClient: client,
        endpoint: Uri.parse('https://example.test/reverse'),
      );

      expect(
        await geocoder.reverse(-6.235537, 106.62144),
        'Jl. Danau Kelapa Dua Raya No. 19, Depok, Jawa Barat, Indonesia',
      );
    });

    test('adds the house number for a nearby street result', () async {
      final client = MockClient((request) async {
        if (request.url.queryParameters['type'] == 'street') {
          return http.Response(
            jsonEncode({
              'results': [
                {
                  'lat': -6.235537,
                  'lon': 106.62144,
                  'distance': 1.0,
                  'result_type': 'street',
                  'street': 'Jl. Danau Kelapa Dua Raya',
                  'formatted': 'Jl. Danau Kelapa Dua Raya',
                },
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'results': [
              {
                'lat': -6.235537,
                'lon': 106.62144,
                'distance': 4.0,
                'result_type': 'building',
                'street': 'Jl. Danau Kelapa Dua Raya',
                'housenumber': '18',
                'formatted':
                    'Jl. Danau Kelapa Dua Raya 18, Depok, Jawa Barat, Indonesia',
                'address_line2':
                    'Jl. Danau Kelapa Dua Raya 18, Depok, Jawa Barat, Indonesia',
              },
            ],
          }),
          200,
        );
      });

      final geocoder = GeoapifyReverseGeocoder(
        apiKey: 'test-key',
        httpClient: client,
        endpoint: Uri.parse('https://example.test/reverse'),
      );

      expect(
        await geocoder.reverse(-6.235537, 106.62144),
        'Jl. Danau Kelapa Dua Raya No. 18, Depok, Jawa Barat, Indonesia',
      );
    });

    test('does not duplicate the No. prefix in the house number', () async {
      final client = MockClient((request) async {
        if (request.url.queryParameters['type'] == 'street') {
          return http.Response(
            jsonEncode({
              'results': [
                {
                  'lat': -6.235537,
                  'lon': 106.62144,
                  'distance': 1.0,
                  'result_type': 'street',
                  'street': 'Jl. Danau Kelapa Dua Raya',
                  'formatted': 'Jl. Danau Kelapa Dua Raya',
                },
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'results': [
              {
                'lat': -6.235537,
                'lon': 106.62144,
                'distance': 2.0,
                'result_type': 'street',
                'street': 'Jl. Danau Kelapa Dua Raya',
                'housenumber': 'No. 18',
                'formatted': 'Jl. Danau Kelapa Dua Raya No. 18',
              },
            ],
          }),
          200,
        );
      });

      final geocoder = GeoapifyReverseGeocoder(
        apiKey: 'test-key',
        httpClient: client,
        endpoint: Uri.parse('https://example.test/reverse'),
      );

      expect(
        await geocoder.reverse(-6.235537, 106.62144),
        'Jl. Danau Kelapa Dua Raya No. 18',
      );
    });

    test('rejects a house number farther than 5 meters', () async {
      final client = MockClient((request) async {
        if (request.url.queryParameters['type'] == 'street') {
          return http.Response(
            jsonEncode({
              'results': [
                {
                  'lat': -6.235537,
                  'lon': 106.62144,
                  'distance': 1.0,
                  'result_type': 'street',
                  'street': 'Jl. Danau Kelapa Dua Raya',
                  'formatted':
                      'Jl. Danau Kelapa Dua Raya, Depok, Jawa Barat, Indonesia',
                  'address_line2':
                      'Jl. Danau Kelapa Dua Raya, Depok, Jawa Barat, '
                      'Indonesia',
                },
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'results': [
              {
                'lat': -6.235537,
                'lon': 106.62144,
                'distance': 30.0,
                'result_type': 'building',
                'street': 'Jl. Danau Kelapa Dua Raya',
                'housenumber': '18',
                'formatted': 'Jl. Danau Kelapa Dua Raya 18',
              },
            ],
          }),
          200,
        );
      });

      final geocoder = GeoapifyReverseGeocoder(
        apiKey: 'test-key',
        httpClient: client,
        endpoint: Uri.parse('https://example.test/reverse'),
      );

      expect(
        await geocoder.reverse(-6.235537, 106.62144),
        'Jl. Danau Kelapa Dua Raya, Depok, Jawa Barat, Indonesia',
      );
    });

    test('rejects a nearby house number on a different street', () async {
      final client = MockClient((request) async {
        if (request.url.queryParameters['type'] == 'street') {
          return http.Response(
            jsonEncode({
              'results': [
                {
                  'lat': -6.235537,
                  'lon': 106.62144,
                  'distance': 1.0,
                  'result_type': 'street',
                  'street': 'Jl. Danau Kelapa Dua Raya',
                  'formatted': 'Jl. Danau Kelapa Dua Raya',
                },
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'results': [
              {
                'lat': -6.235537,
                'lon': 106.62144,
                'distance': 2.0,
                'result_type': 'building',
                'street': 'Jl. Layar IV',
                'housenumber': '18',
                'formatted': 'Jl. Layar IV No. 18',
              },
            ],
          }),
          200,
        );
      });

      final geocoder = GeoapifyReverseGeocoder(
        apiKey: 'test-key',
        httpClient: client,
        endpoint: Uri.parse('https://example.test/reverse'),
      );

      expect(
        await geocoder.reverse(-6.235537, 106.62144),
        'Jl. Danau Kelapa Dua Raya',
      );
    });

    test('returns null when the nearest street is far away', () async {
      final client = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'results': [
              {
                'lat': -6.23,
                'lon': 106.62,
                'distance': 120.0,
                'result_type': 'street',
                'street': 'Jl. Jauh',
                'formatted': 'Jl. Jauh No. 1',
              },
            ],
          }),
          200,
        );
      });

      final geocoder = GeoapifyReverseGeocoder(
        apiKey: 'test-key',
        httpClient: client,
        endpoint: Uri.parse('https://example.test/reverse'),
      );

      expect(await geocoder.reverse(-6.235537, 106.62144), isNull);
    });

    test('returns null on empty, server and malformed responses', () async {
      Future<String?> call(http.Response response) {
        return GeoapifyReverseGeocoder(
          apiKey: 'test-key',
          httpClient: MockClient((_) async => response),
          endpoint: Uri.parse('https://example.test/reverse'),
        ).reverse(-6.2, 106.8);
      }

      expect(await call(http.Response('{"results":[]}', 200)), isNull);
      expect(await call(http.Response('oops', 500)), isNull);
      expect(await call(http.Response('not json', 200)), isNull);
    });

    test('does not call the network without an API key', () async {
      var called = false;
      final geocoder = GeoapifyReverseGeocoder(
        apiKey: '',
        httpClient: MockClient((_) async {
          called = true;
          return http.Response('{}', 200);
        }),
        endpoint: Uri.parse('https://example.test/reverse'),
      );

      expect(await geocoder.reverse(-6.2, 106.8), isNull);
      expect(called, isFalse);
    });
  });

  group('ReverseGeocodeCache throttling and distance rules', () {
    late _FakeReverseGeocoder geocoder;
    late ReverseGeocodeCache cache;
    late DateTime now;

    setUp(() {
      now = DateTime(2026, 1, 1, 10);
      geocoder = _FakeReverseGeocoder(['Alamat A', 'Alamat B', 'Alamat C']);
      cache = ReverseGeocodeCache(
        geocoder: geocoder,
        clock: () => now,
        ttl: const Duration(minutes: 5),
        minInterval: const Duration(seconds: 6),
        minDistanceMeters: 30,
      );
    });

    test('resolves once and reuses the cached address', () async {
      expect(await cache.resolve(latitude: -6.2, longitude: 106.8), 'Alamat A');
      expect(geocoder.calls, 1);

      now = now.add(const Duration(seconds: 10));
      expect(await cache.resolve(latitude: -6.2, longitude: 106.8), 'Alamat A');
      expect(geocoder.calls, 1);
      expect(cache.addressFor(-6.20001, 106.80001), 'Alamat A');
    });

    test('requests again after moving beyond the distance threshold', () async {
      await cache.resolve(latitude: -6.2, longitude: 106.8);
      now = now.add(const Duration(seconds: 10));

      // ~1.1 km north.
      final result = await cache.resolve(latitude: -6.19, longitude: 106.8);

      expect(result, 'Alamat B');
      expect(geocoder.calls, 2);
      expect(cache.addressFor(-6.2, 106.8), isNull);
      expect(cache.addressFor(-6.19, 106.8), 'Alamat B');
    });

    test(
      'never calls the endpoint more often than the throttle window',
      () async {
        await cache.resolve(latitude: -6.2, longitude: 106.8);

        // Move far, but only 2 seconds after the last request.
        now = now.add(const Duration(seconds: 2));
        expect(
          cache.shouldRefresh(-6.1, 106.8),
          isFalse,
          reason: 'requests must be throttled',
        );
        final throttled = await cache.resolve(latitude: -6.1, longitude: 106.8);

        expect(throttled, isNull);
        expect(geocoder.calls, 1);
      },
    );

    test('retries after the throttle window', () async {
      await cache.resolve(latitude: -6.2, longitude: 106.8);
      now = now.add(const Duration(seconds: 7));

      final result = await cache.resolve(latitude: -6.1, longitude: 106.8);

      expect(result, 'Alamat B');
      expect(geocoder.calls, 2);
    });

    test(
      'a failure does not attach an old area address to a new area',
      () async {
        geocoder = _FakeReverseGeocoder(['Alamat A', null]);
        cache = ReverseGeocodeCache(
          geocoder: geocoder,
          clock: () => now,
          ttl: const Duration(minutes: 5),
          minInterval: const Duration(seconds: 6),
          minDistanceMeters: 30,
        );

        await cache.resolve(latitude: -6.2, longitude: 106.8);
        now = now.add(const Duration(seconds: 10));
        final result = await cache.resolve(latitude: -6.1, longitude: 106.8);

        expect(result, isNull);
        expect(cache.addressFor(-6.1, 106.8), isNull);
      },
    );

    test('refreshes after the TTL even without movement', () async {
      geocoder = _FakeReverseGeocoder(['Alamat A', 'Alamat A2']);
      cache = ReverseGeocodeCache(
        geocoder: geocoder,
        clock: () => now,
        ttl: const Duration(minutes: 5),
        minInterval: const Duration(seconds: 6),
        minDistanceMeters: 30,
      );

      await cache.resolve(latitude: -6.2, longitude: 106.8);
      now = now.add(const Duration(minutes: 6));

      expect(cache.shouldRefresh(-6.2, 106.8), isTrue);
      expect(
        await cache.resolve(latitude: -6.2, longitude: 106.8),
        'Alamat A2',
      );
      expect(geocoder.calls, 2);
    });
  });
}
