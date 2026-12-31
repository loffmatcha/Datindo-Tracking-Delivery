import 'package:dispatch_tracking/core/utils/app_time.dart';

/// Driver profile model — extends User with vehicle information.
class Driver {
  final String id;
  final String vehicleType;

  /// Deprecated: plates are now captured per task. Kept for backward
  /// compatibility with older driver rows.
  final String licensePlate;
  final bool isOnline;
  final double? currentLat;
  final double? currentLng;
  final DateTime createdAt;
  final DateTime updatedAt;

  // Joined from users collection for display
  final String? name;
  final String? phone;
  final String? email;

  const Driver({
    required this.id,
    required this.vehicleType,
    required this.licensePlate,
    required this.isOnline,
    this.currentLat,
    this.currentLng,
    required this.createdAt,
    required this.updatedAt,
    this.name,
    this.phone,
    this.email,
  });

  factory Driver.fromJson(Map<String, dynamic> json) {
    return Driver(
      id: json['id'] ?? '',
      vehicleType: json['vehicle_type'] ?? '',
      licensePlate: json['license_plate'] ?? '',
      isOnline: json['is_online'] ?? false,
      currentLat: null, // Locations are stored in locations table now
      currentLng: null,
      createdAt: json['created_at'] != null
          ? DateTime.parse(json['created_at'])
          : DateTime.now(),
      updatedAt: json['updated_at'] != null
          ? DateTime.parse(json['updated_at'])
          : DateTime.now(),
      // name, phone, email come from joined users table query in Supabase: users(name, phone, email)
      name: json['users'] != null ? json['users']['name'] : json['name'],
      phone: json['users'] != null ? json['users']['phone'] : json['phone'],
      email: json['users'] != null ? json['users']['email'] : json['email'],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'vehicle_type': vehicleType,
      'license_plate': licensePlate.trim().isEmpty ? null : licensePlate.trim(),
      'is_online': isOnline,
      'created_at': AppTime.toUtcIso(createdAt),
      'updated_at': AppTime.toUtcIso(updatedAt),
    };
  }

  Driver copyWith({
    String? id,
    String? vehicleType,
    String? licensePlate,
    bool? isOnline,
    double? currentLat,
    double? currentLng,
    DateTime? createdAt,
    DateTime? updatedAt,
    String? name,
    String? phone,
    String? email,
  }) {
    return Driver(
      id: id ?? this.id,
      vehicleType: vehicleType ?? this.vehicleType,
      licensePlate: licensePlate ?? this.licensePlate,
      isOnline: isOnline ?? this.isOnline,
      currentLat: currentLat ?? this.currentLat,
      currentLng: currentLng ?? this.currentLng,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      name: name ?? this.name,
      phone: phone ?? this.phone,
      email: email ?? this.email,
    );
  }
}
