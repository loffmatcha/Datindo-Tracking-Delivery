import 'package:dispatch_tracking/core/config/map_config.dart';

/// Geoapify endpoints and quality thresholds used by driver navigation.
///
/// The API key is the same build-time key as [MapConfig]; it is never read
/// from source control. Geocoding and routing are separate calls so a poor
/// address match can be rejected instead of being silently turned into a
/// route.
class GeoapifyApi {
  GeoapifyApi._();

  static const String geocodingEndpoint =
      'https://api.geoapify.com/v1/geocode/search';
  static const String reverseGeocodingEndpoint =
      'https://api.geoapify.com/v1/geocode/reverse';
  static const String routingEndpoint = 'https://api.geoapify.com/v1/routing';

  static const Duration geocodingTimeout = Duration(seconds: 12);
  static const Duration reverseGeocodeTimeout = Duration(seconds: 8);
  static const Duration routingTimeout = Duration(seconds: 18);

  /// At or above this confidence the top result is used without asking.
  static const double reliableConfidence = 0.8;

  /// Below this confidence the address is treated as unresolved. Between the
  /// two thresholds the result is shown to the driver for confirmation.
  static const double minimumConfidence = 0.4;

  static const int candidateLimit = 3;
  static const String language = 'id';

  static String get apiKey => MapConfig.apiKey;
  static bool get hasApiKey => apiKey.isNotEmpty;
}
