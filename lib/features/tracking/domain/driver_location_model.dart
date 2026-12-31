import 'package:dispatch_tracking/core/utils/app_time.dart';

/// Driver location model for Supabase (Locations table).
class DriverLocation {
  final double latitude;
  final double longitude;
  final DateTime updatedAt;

  const DriverLocation({
    required this.latitude,
    required this.longitude,
    required this.updatedAt,
  });

  factory DriverLocation.fromJson(Map<String, dynamic> json) {
    return DriverLocation(
      latitude: (json['latitude'] as num?)?.toDouble() ?? 0.0,
      longitude: (json['longitude'] as num?)?.toDouble() ?? 0.0,
      updatedAt: json['updated_at'] != null
          ? DateTime.parse(json['updated_at'])
          : DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'latitude': latitude,
      'longitude': longitude,
      'updated_at': AppTime.toUtcIso(updatedAt),
    };
  }

  // Legacy getters for UI compatibility
  int get timestamp => updatedAt.millisecondsSinceEpoch;
  bool get isTracking => true;
  DateTime get dateTime => updatedAt;
}
