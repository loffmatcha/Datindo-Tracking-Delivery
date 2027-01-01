import 'package:dispatch_tracking/core/utils/app_time.dart';

/// Master data for a vehicle license plate.
class VehiclePlate {
  final String id;
  final String plateNumber;
  final String? vehicleType;
  final bool isActive;
  final DateTime createdAt;
  final DateTime updatedAt;

  const VehiclePlate({
    required this.id,
    required this.plateNumber,
    this.vehicleType,
    required this.isActive,
    required this.createdAt,
    required this.updatedAt,
  });

  factory VehiclePlate.fromJson(Map<String, dynamic> json) {
    return VehiclePlate(
      id: (json['id'] ?? '').toString(),
      plateNumber: (json['plate_number'] ?? '').toString(),
      vehicleType: (json['vehicle_type'] as String?)?.trim(),
      isActive: json['is_active'] == true,
      createdAt: json['created_at'] != null
          ? DateTime.parse(json['created_at'])
          : DateTime.now(),
      updatedAt: json['updated_at'] != null
          ? DateTime.parse(json['updated_at'])
          : DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
    'plate_number': plateNumber.trim().toUpperCase(),
    'vehicle_type': (vehicleType ?? '').trim().isEmpty
        ? null
        : vehicleType!.trim(),
    'is_active': isActive,
    'updated_at': AppTime.nowUtcIso(),
  };
}
