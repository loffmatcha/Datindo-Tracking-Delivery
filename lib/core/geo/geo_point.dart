/// A latitude/longitude pair that is only trusted after [isValid].
///
/// Coordinates always come from a GPS position or a geocoding result. Nothing
/// in the navigation code fabricates a coordinate for an unresolved address.
class GeoPoint {
  const GeoPoint(this.latitude, this.longitude);

  final double latitude;
  final double longitude;

  bool get isValid =>
      latitude.isFinite &&
      longitude.isFinite &&
      latitude >= -90 &&
      latitude <= 90 &&
      longitude >= -180 &&
      longitude <= 180;

  static double? _asDouble(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '');
  }

  /// Reads the `lat`/`lon` shape used by Geoapify, or returns null.
  static GeoPoint? tryParse(dynamic latitude, dynamic longitude) {
    final lat = _asDouble(latitude);
    final lon = _asDouble(longitude);
    if (lat == null || lon == null) return null;
    final point = GeoPoint(lat, lon);
    return point.isValid ? point : null;
  }

  @override
  bool operator ==(Object other) {
    return other is GeoPoint &&
        other.latitude == latitude &&
        other.longitude == longitude;
  }

  @override
  int get hashCode => Object.hash(latitude, longitude);

  @override
  String toString() => 'GeoPoint($latitude, $longitude)';
}
