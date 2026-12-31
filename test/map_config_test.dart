import 'package:flutter_test/flutter_test.dart';

import 'package:dispatch_tracking/core/config/map_config.dart';

void main() {
  group('Geoapify style URL', () {
    test('is not built when the API key is missing or blank', () {
      expect(MapConfig.buildStyleUrl(apiKey: ''), isNull);
      expect(MapConfig.buildStyleUrl(apiKey: '   '), isNull);
    });

    test('uses the official Geoapify style endpoint and the vector style', () {
      final url = MapConfig.buildStyleUrl(
        apiKey: 'test-key',
        styleId: 'osm-bright',
      );

      expect(url, isNotNull);
      final uri = Uri.parse(url!);
      expect(uri.scheme, 'https');
      expect(uri.host, 'maps.geoapify.com');
      expect(uri.path, '/v1/styles/osm-bright/style.json');
      expect(uri.queryParameters['apiKey'], 'test-key');
    });

    test('a blank style id falls back to the default vector style', () {
      final uri = Uri.parse(
        MapConfig.buildStyleUrl(apiKey: 'test-key', styleId: '  ')!,
      );

      expect(uri.path, contains(MapConfig.defaultStyleId));
    });

    test('missing build-time key yields the controlled no-map state', () {
      // Tests run without --dart-define, which is exactly the misconfigured
      // build the screen must handle without throwing.
      expect(MapConfig.hasApiKey, isFalse);
      expect(MapConfig.styleUrl, isNull);
    });

    test('required attribution covers Geoapify, OSM and OpenMapTiles', () {
      expect(MapConfig.attributionText, contains('Geoapify'));
      expect(MapConfig.attributionText, contains('OpenStreetMap'));
      expect(MapConfig.attributionText, contains('OpenMapTiles'));
    });
  });
}
