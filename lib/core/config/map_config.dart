/// Build-time configuration for the MapLibre / Geoapify map.
///
/// The key is supplied with `--dart-define=GEOAPIFY_API_KEY=...` and is never
/// stored in source control. A key embedded in a mobile binary can still be
/// extracted, so restrict it to the app's bundle identifiers and monitor the
/// Geoapify quota instead of treating it as a server-side secret.
class MapConfig {
  MapConfig._();

  static const String _configuredApiKey = String.fromEnvironment(
    'GEOAPIFY_API_KEY',
  );

  static const String _configuredStyleId = String.fromEnvironment(
    'GEOAPIFY_STYLE_ID',
    defaultValue: defaultStyleId,
  );

  static const String defaultStyleId = 'osm-bright';
  static const String mapHost = 'maps.geoapify.com';

  /// Attribution required by the Geoapify free plan and the OSM/OpenMapTiles
  /// data used to build the vector tiles.
  static const String attributionText =
      'Powered by Geoapify • © OpenStreetMap contributors • © OpenMapTiles';

  static const double defaultLatitude = -6.200000;
  static const double defaultLongitude = 106.816666;
  static const double defaultZoom = 12.0;

  static String get apiKey => _configuredApiKey.trim();

  static String get styleId {
    final value = _configuredStyleId.trim();
    return value.isEmpty ? defaultStyleId : value;
  }

  static bool get hasApiKey => apiKey.isNotEmpty;

  /// A MapLibre-compatible vector style URL, or null when no key is configured.
  static String? get styleUrl =>
      buildStyleUrl(apiKey: apiKey, styleId: styleId);

  /// Pure helper so missing-key and URL-building behavior can be tested without
  /// changing compile-time environment values.
  static String? buildStyleUrl({
    required String apiKey,
    String styleId = defaultStyleId,
  }) {
    final key = apiKey.trim();
    if (key.isEmpty) return null;

    final style = styleId.trim().isEmpty ? defaultStyleId : styleId.trim();
    return Uri.https(mapHost, '/v1/styles/$style/style.json', <String, String>{
      'apiKey': key,
    }).toString();
  }
}
