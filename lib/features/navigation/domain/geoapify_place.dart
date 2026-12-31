import 'package:dispatch_tracking/core/config/geoapify_api.dart';
import 'package:dispatch_tracking/core/geo/geo_point.dart';

/// A validated forward-geocoding result.
class GeoapifyPlace {
  const GeoapifyPlace({
    required this.point,
    required this.formattedAddress,
    required this.confidence,
    this.matchType,
    this.resultType,
    this.countryCode,
  });

  final GeoPoint point;
  final String formattedAddress;
  final double confidence;
  final String? matchType;
  final String? resultType;
  final String? countryCode;

  /// Parses one Geoapify JSON result. Returns null when the coordinates are
  /// missing or outside the valid range, so a malformed result can never be
  /// rendered as a real place.
  static GeoapifyPlace? tryParse(Map<String, dynamic> json) {
    final point = GeoPoint.tryParse(json['lat'], json['lon']);
    if (point == null) return null;

    final rank = json['rank'];
    final confidence = rank is Map ? _asDouble(rank['confidence']) ?? 0.0 : 0.0;
    final formatted = _formattedAddress(json);

    return GeoapifyPlace(
      point: point,
      formattedAddress: formatted,
      confidence: confidence.clamp(0.0, 1.0),
      matchType: rank is Map ? rank['match_type'] as String? : null,
      resultType: json['result_type'] as String?,
      countryCode: json['country_code'] as String?,
    );
  }

  static String _formattedAddress(Map<String, dynamic> json) {
    final formatted = (json['formatted'] as String?)?.trim();
    if (formatted != null && formatted.isNotEmpty) return formatted;

    final line1 = (json['address_line1'] as String?)?.trim() ?? '';
    final line2 = (json['address_line2'] as String?)?.trim() ?? '';
    final joined = [line1, line2].where((part) => part.isNotEmpty).join(', ');
    if (joined.isNotEmpty) return joined;

    final name = (json['name'] as String?)?.trim();
    if (name != null && name.isNotEmpty) return name;
    return 'Lokasi tanpa nama';
  }

  static double? _asDouble(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '');
  }

  bool get isReliable => confidence >= GeoapifyApi.reliableConfidence;

  @override
  bool operator ==(Object other) {
    return other is GeoapifyPlace &&
        other.point == point &&
        other.formattedAddress == formattedAddress &&
        other.confidence == confidence;
  }

  @override
  int get hashCode => Object.hash(point, formattedAddress, confidence);
}
