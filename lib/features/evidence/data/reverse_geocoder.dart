import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import 'package:dispatch_tracking/core/config/geoapify_api.dart';
import 'package:dispatch_tracking/features/navigation/domain/geoapify_place.dart';

/// Reverse geocoding seam so the camera overlay can be tested without HTTP.
abstract class ReverseGeocoder {
  /// Returns a human-readable address for the coordinate, or null when it
  /// cannot be resolved. Never throws.
  Future<String?> reverse(double latitude, double longitude);
}

/// Geoapify reverse geocoding using the same API key/HTTP client family as the
/// navigation geocoder.
class GeoapifyReverseGeocoder implements ReverseGeocoder {
  GeoapifyReverseGeocoder({
    String? apiKey,
    http.Client? httpClient,
    Uri? endpoint,
    Duration? timeout,
  }) : _apiKey = (apiKey ?? GeoapifyApi.apiKey).trim(),
       _httpClient = httpClient ?? http.Client(),
       _endpoint = endpoint ?? Uri.parse(GeoapifyApi.reverseGeocodingEndpoint),
       _timeout = timeout ?? GeoapifyApi.reverseGeocodeTimeout;

  final String _apiKey;
  final http.Client _httpClient;
  final Uri _endpoint;
  final Duration _timeout;

  /// House numbers further than this from the fix are not used; the nearest
  /// road name is shown instead.
  static const double maxHousenumberDistanceMeters = 5.0;

  /// A street result further than this is considered unrelated to the fix.
  static const double maxStreetDistanceMeters = 50.0;

  @override
  Future<String?> reverse(double latitude, double longitude) async {
    if (_apiKey.isEmpty) return null;
    if (!latitude.isFinite || !longitude.isFinite) return null;
    if (latitude.abs() > 90 || longitude.abs() > 180) return null;

    try {
      // 1) Road-level anchor (nearest street name).
      // 2) Ordinary reverse results (candidates for a nearby house number).
      final responses = await Future.wait([
        _requestReverse(latitude, longitude, type: 'street', limit: 1),
        _requestReverse(latitude, longitude, limit: 5),
      ]);
      final streetResults = responses[0];
      final candidateResults = responses[1];

      final anchor = _nearestWithStreet(
        streetResults,
        latitude,
        longitude,
        maxStreetDistanceMeters,
      );
      final anchorStreet = (anchor?['street'] as String?)?.trim();

      if (anchor != null && anchorStreet != null && anchorStreet.isNotEmpty) {
        final nearbyNumber = _nearestHousenumber(
          candidateResults,
          latitude,
          longitude,
          anchorStreet,
        );
        if (nearbyNumber != null) {
          final place = GeoapifyPlace.tryParse(nearbyNumber);
          final address = _streetFirstAddress(
            nearbyNumber,
            place?.formattedAddress ?? '',
          );
          if (address.isNotEmpty) return address;
        }

        // No house number within range: show the road name without a number.
        final streetOnly = Map<String, dynamic>.from(anchor)
          ..remove('housenumber');
        final place = GeoapifyPlace.tryParse(streetOnly);
        final address = _streetFirstAddress(
          streetOnly,
          place?.formattedAddress ?? '',
        );
        return address.isEmpty ? null : address;
      }

      // No road anchor: use a plain result only when it is actually close.
      final fallback = _nearestWithStreet(
        candidateResults,
        latitude,
        longitude,
        maxStreetDistanceMeters,
      );
      if (fallback != null) {
        final safe = Map<String, dynamic>.from(fallback);
        final distance = _resultDistance(fallback, latitude, longitude);
        if (distance == null || distance > maxHousenumberDistanceMeters) {
          safe.remove('housenumber');
        }
        final place = GeoapifyPlace.tryParse(safe);
        final address = _streetFirstAddress(
          safe,
          place?.formattedAddress ?? '',
        );
        if (address.isNotEmpty) return address;
      }
      final first = candidateResults.isEmpty ? null : candidateResults.first;
      if (first == null) return null;
      final distance = _resultDistance(first, latitude, longitude);
      if (distance == null || distance > maxHousenumberDistanceMeters) {
        return null;
      }
      final place = GeoapifyPlace.tryParse(first);
      if (place == null) return null;
      final address = _streetFirstAddress(first, place.formattedAddress);
      return address.isEmpty ? null : address;
    } catch (_) {
      // Never surface the request URI (it contains the API key).
      return null;
    }
  }

  Future<List<Map<String, dynamic>>> _requestReverse(
    double latitude,
    double longitude, {
    String? type,
    required int limit,
  }) async {
    try {
      final params = <String, String>{
        'lat': latitude.toStringAsFixed(6),
        'lon': longitude.toStringAsFixed(6),
        'format': 'json',
        'limit': '$limit',
        'lang': GeoapifyApi.language,
        'apiKey': _apiKey,
      };
      if (type != null) params['type'] = type;
      final uri = _endpoint.replace(queryParameters: params);
      final response = await _httpClient.get(uri).timeout(_timeout);
      if (response.statusCode != 200) return const [];
      final decoded = jsonDecode(response.body);
      if (decoded is! Map) return const [];
      final results = decoded['results'];
      if (results is! List) return const [];
      return results
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// Returns the closest result that has a street name within [maxMeters].
  static Map<String, dynamic>? _nearestWithStreet(
    List<Map<String, dynamic>> results,
    double latitude,
    double longitude,
    double maxMeters,
  ) {
    Map<String, dynamic>? best;
    double? bestDistance;
    for (final result in results) {
      final street = (result['street'] as String?)?.trim();
      if (street == null || street.isEmpty) continue;
      final distance = _resultDistance(result, latitude, longitude);
      if (distance == null || distance > maxMeters) continue;
      if (bestDistance == null || distance < bestDistance) {
        best = result;
        bestDistance = distance;
      }
    }
    return best;
  }

  /// Finds the closest result with a house number within
  /// [maxHousenumberDistanceMeters] whose street matches [anchorStreet].
  static Map<String, dynamic>? _nearestHousenumber(
    List<Map<String, dynamic>> results,
    double latitude,
    double longitude,
    String anchorStreet,
  ) {
    final normalizedAnchor = _normalizeStreet(anchorStreet);
    Map<String, dynamic>? best;
    double? bestDistance;
    for (final result in results) {
      final number = _normalizeHousenumber(result['housenumber'] as String?);
      if (number == null) continue;
      final street = (result['street'] as String?)?.trim();
      if (street == null || street.isEmpty) continue;
      if (_normalizeStreet(street) != normalizedAnchor) continue;
      final distance = _resultDistance(result, latitude, longitude);
      if (distance == null || distance > maxHousenumberDistanceMeters) {
        continue;
      }
      if (bestDistance == null || distance < bestDistance) {
        best = result;
        bestDistance = distance;
      }
    }
    return best;
  }

  static double? _resultDistance(
    Map<String, dynamic> result,
    double latitude,
    double longitude,
  ) {
    final distance = result['distance'];
    if (distance is num) return distance.toDouble();
    final rLat = (result['lat'] as num?)?.toDouble();
    final rLon = (result['lon'] as num?)?.toDouble();
    if (rLat == null || rLon == null) return null;
    return _haversineMeters(latitude, longitude, rLat, rLon);
  }

  static String _normalizeStreet(String value) {
    return value
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'\s+'), ' ');
  }

  static double _haversineMeters(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    const earthRadius = 6371000.0;
    final dLat = _radians(lat2 - lat1);
    final dLon = _radians(lon2 - lon1);
    final a =
        math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(_radians(lat1)) *
            math.cos(_radians(lat2)) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    return earthRadius * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }

  static double _radians(double degrees) => degrees * math.pi / 180.0;

  /// Builds the display address from the structured street fields first.
  ///
  /// Geoapify can return a nearby POI (amenity/building such as a mosque or
  /// shop) whose `formatted` starts with that POI name, or a street-level
  /// result without the house number. Using `street` + `housenumber` (when
  /// present) gives "Jl. X No. 18, <area>" and still falls back to the
  /// formatted address when no street field exists.
  static String _streetFirstAddress(
    Map<String, dynamic> json,
    String fallback,
  ) {
    final street = (json['street'] as String?)?.trim();
    if (street == null || street.isEmpty) return fallback;

    final streetLine = _streetLine(street, json['housenumber'] as String?);
    final line2 = (json['address_line2'] as String?)?.trim();
    if (line2 == null || line2.isEmpty) return streetLine;

    final lowerStreet = street.toLowerCase();
    final rest = line2
        .split(',')
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .where((part) {
          final lower = part.toLowerCase();
          // Drop the duplicated street / house-number part from line2.
          if (lower == lowerStreet) return false;
          if (lower.startsWith('$lowerStreet ') || lower.endsWith(' $lowerStreet')) {
            return false;
          }
          return true;
        })
        .toList();

    return rest.isEmpty ? streetLine : '$streetLine, ${rest.join(', ')}';
  }

  static String _streetLine(String street, String? rawHousenumber) {
    final number = _normalizeHousenumber(rawHousenumber);
    return number == null ? street : '$street No. $number';
  }

  static String? _normalizeHousenumber(String? raw) {
    if (raw == null) return null;
    var value = raw.trim();
    if (value.isEmpty) return null;
    // Avoid "No. No. 18" when the provider already prefixed the number.
    value = value.replaceFirst(RegExp(r'^no\.?\s*', caseSensitive: false), '');
    return value.trim().isEmpty ? null : value.trim();
  }
}

/// Throttled, distance-aware reverse-geocoding cache for the live overlay.
///
/// The camera overlay polls GPS every second but must not call Geoapify every
/// frame. A request is allowed only when the position moved beyond
/// [minDistanceMeters], the cached value expired, and [minInterval] elapsed.
class ReverseGeocodeCache {
  ReverseGeocodeCache({
    required ReverseGeocoder geocoder,
    DateTime Function()? clock,
    this.ttl = const Duration(minutes: 5),
    this.minInterval = const Duration(seconds: 6),
    this.minDistanceMeters = 30,
  }) : _geocoder = geocoder,
       _clock = clock ?? DateTime.now;

  final ReverseGeocoder _geocoder;
  final DateTime Function() _clock;
  final Duration ttl;
  final Duration minInterval;
  final double minDistanceMeters;

  String? _address;
  double? _addressLat;
  double? _addressLng;
  DateTime? _resolvedAt;
  DateTime? _lastRequestAt;
  String? _inFlightKey;
  bool _loading = false;

  bool get isLoading => _loading;
  String? get address => _address;

  /// True when the overlay should ask for a new address for this point.
  bool shouldRefresh(double latitude, double longitude) {
    final now = _clock();
    final last = _lastRequestAt;
    if (last != null && now.difference(last) < minInterval) return false;

    if (_address == null || _addressLat == null || _addressLng == null) {
      return true;
    }
    if (_distanceMeters(_addressLat!, _addressLng!, latitude, longitude) >
        minDistanceMeters) {
      return true;
    }
    final resolvedAt = _resolvedAt;
    if (resolvedAt == null) return true;
    return now.difference(resolvedAt) >= ttl;
  }

  /// Returns the cached address only when it belongs to this coordinate area.
  ///
  /// This is what the shutter freezes: an address resolved for a different
  /// position is never attached to the photo.
  String? addressFor(double latitude, double longitude) {
    final address = _address;
    final lat = _addressLat;
    final lng = _addressLng;
    if (address == null || lat == null || lng == null) return null;
    return _distanceMeters(lat, lng, latitude, longitude) <= minDistanceMeters
        ? address
        : null;
  }

  Future<String?> resolve({
    required double latitude,
    required double longitude,
    bool force = false,
  }) async {
    final key = _key(latitude, longitude);
    if (_inFlightKey == key) return addressFor(latitude, longitude);
    if (!force && !shouldRefresh(latitude, longitude)) {
      return addressFor(latitude, longitude);
    }

    _loading = true;
    _inFlightKey = key;
    _lastRequestAt = _clock();
    try {
      final result = await _geocoder.reverse(latitude, longitude);
      final trimmed = result?.trim();
      if (trimmed != null && trimmed.isNotEmpty) {
        _address = trimmed;
        _addressLat = latitude;
        _addressLng = longitude;
        _resolvedAt = _clock();
      } else if (_distanceMeters(
            _addressLat ?? latitude,
            _addressLng ?? longitude,
            latitude,
            longitude,
          ) >
          minDistanceMeters) {
        // The old address belongs to a different area; do not misrepresent it.
        _address = null;
        _addressLat = null;
        _addressLng = null;
        _resolvedAt = null;
      }
      return addressFor(latitude, longitude);
    } finally {
      _loading = false;
      _inFlightKey = null;
    }
  }

  static String _key(double latitude, double longitude) {
    return '${latitude.toStringAsFixed(4)}:${longitude.toStringAsFixed(4)}';
  }

  static double _distanceMeters(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    const earthRadius = 6371000.0;
    final dLat = _radians(lat2 - lat1);
    final dLon = _radians(lon2 - lon1);
    final a =
        math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(_radians(lat1)) *
            math.cos(_radians(lat2)) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    return earthRadius * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }

  static double _radians(double degrees) => degrees * math.pi / 180.0;
}
