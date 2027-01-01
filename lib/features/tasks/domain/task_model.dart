import 'package:dispatch_tracking/core/constants/app_constants.dart';
import 'package:dispatch_tracking/core/constants/enums.dart';
import 'package:dispatch_tracking/core/utils/app_time.dart';

double? _toDouble(dynamic value) {
  if (value == null) return null;
  if (value is num) return value.toDouble();
  return double.tryParse(value.toString());
}

/// Task model �?" the core domain entity.
class Task {
  final String taskId;
  final String adminId;
  final String? assignedDriverId;
  final String? suggestedDriverId;
  final String taskType;
  final String? itemName;
  final String vehicleRequired;
  final String itemSize;
  final double? itemLengthCm;
  final double? itemWidthCm;
  final double? itemHeightCm;
  final String? licensePlate;
  final String? notes;
  final String pickupLocation;
  final String destinationLocation;
  final double? pickupLat;
  final double? pickupLng;
  final double? destinationLat;
  final double? destinationLng;
  final TaskStatus status;
  final String? rejectionReason;
  final DateTime createdAt;
  final DateTime? completedAt;
  final DateTime updatedAt;
  final String? pickupEvidenceUrl;
  final String? deliveryEvidenceUrl;

  // Joined fields for display (not stored in Tasks table)
  final String? assignedDriverName;
  final String? suggestedDriverName;
  final String? adminName;

  const Task({
    required this.taskId,
    required this.adminId,
    this.assignedDriverId,
    this.suggestedDriverId,
    required this.taskType,
    this.itemName,
    required this.vehicleRequired,
    required this.itemSize,
    this.itemLengthCm,
    this.itemWidthCm,
    this.itemHeightCm,
    this.licensePlate,
    this.notes,
    required this.pickupLocation,
    required this.destinationLocation,
    this.pickupLat,
    this.pickupLng,
    this.destinationLat,
    this.destinationLng,
    required this.status,
    this.rejectionReason,
    required this.createdAt,
    this.completedAt,
    required this.updatedAt,
    this.pickupEvidenceUrl,
    this.deliveryEvidenceUrl,
    this.assignedDriverName,
    this.suggestedDriverName,
    this.adminName,
  });

  factory Task.fromJson(Map<String, dynamic> json) {
    return Task(
      taskId: json['id'] ?? '',
      adminId: json['admin_id'] ?? '',
      assignedDriverId: json['assigned_driver_id'],
      suggestedDriverId: json['suggested_driver_id'],
      taskType: json['task_type'] ?? '',
      itemName: json['item_name'] as String?,
      vehicleRequired: json['vehicle_required'] ?? '',
      itemSize: json['item_size'] ?? '',
      itemLengthCm: _toDouble(json['item_length_cm']),
      itemWidthCm: _toDouble(json['item_width_cm']),
      itemHeightCm: _toDouble(json['item_height_cm']),
      licensePlate: json['license_plate'] as String?,
      notes: json['notes'] as String?,
      pickupLocation: json['pickup_location'] ?? '',
      destinationLocation: json['destination_location'] ?? '',
      pickupLat: _toDouble(json['pickup_lat']),
      pickupLng: _toDouble(json['pickup_lng']),
      destinationLat: _toDouble(json['destination_lat']),
      destinationLng: _toDouble(json['destination_lng']),
      status: TaskStatus.fromString(json['status'] ?? 'PENDING'),
      rejectionReason: json['rejection_reason'],
      createdAt: json['created_at'] != null
          ? DateTime.parse(json['created_at'])
          : DateTime.now(),
      completedAt: json['completed_at'] != null
          ? DateTime.parse(json['completed_at'])
          : null,
      updatedAt: json['updated_at'] != null
          ? DateTime.parse(json['updated_at'])
          : DateTime.now(),
      pickupEvidenceUrl: json['pickup_evidence_url'],
      deliveryEvidenceUrl: json['delivery_evidence_url'],

      // Supabase joins can return nested objects. The snapshot columns keep
      // the name readable after a driver account is deleted.
      adminName: json['admin'] != null
          ? json['admin']['name']
          : json['adminName'],
      assignedDriverName: json['assigned_driver'] != null
          ? json['assigned_driver']['users']['name']
          : (json['assignedDriverName'] ?? json['assigned_driver_name']),
      suggestedDriverName: json['suggested_driver'] != null
          ? json['suggested_driver']['users']['name']
          : (json['suggestedDriverName'] ?? json['suggested_driver_name']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'admin_id': adminId,
      'assigned_driver_id': assignedDriverId,
      'suggested_driver_id': suggestedDriverId,
      'task_type': taskType,
      'item_name': itemName,
      'vehicle_required': vehicleRequired,
      'item_size': itemSize,
      'item_length_cm': itemLengthCm,
      'item_width_cm': itemWidthCm,
      'item_height_cm': itemHeightCm,
      'license_plate': licensePlate,
      'notes': notes,
      'pickup_location': pickupLocation,
      'destination_location': destinationLocation,
      'pickup_lat': pickupLat,
      'pickup_lng': pickupLng,
      'destination_lat': destinationLat,
      'destination_lng': destinationLng,
      'status': status.name,
      'rejection_reason': rejectionReason,
      'created_at': AppTime.toUtcIso(createdAt),
      'completed_at': completedAt == null
          ? null
          : AppTime.toUtcIso(completedAt!),
      'updated_at': AppTime.toUtcIso(updatedAt),
      'pickup_evidence_url': pickupEvidenceUrl,
      'delivery_evidence_url': deliveryEvidenceUrl,
    };
  }

  Task copyWith({
    String? taskId,
    String? adminId,
    String? assignedDriverId,
    String? suggestedDriverId,
    String? taskType,
    String? itemName,
    String? vehicleRequired,
    String? itemSize,
    double? itemLengthCm,
    double? itemWidthCm,
    double? itemHeightCm,
    String? licensePlate,
    String? notes,
    String? pickupLocation,
    String? destinationLocation,
    double? pickupLat,
    double? pickupLng,
    double? destinationLat,
    double? destinationLng,
    TaskStatus? status,
    String? rejectionReason,
    DateTime? createdAt,
    DateTime? completedAt,
    DateTime? updatedAt,
    String? pickupEvidenceUrl,
    String? deliveryEvidenceUrl,
    String? assignedDriverName,
    String? suggestedDriverName,
    String? adminName,
  }) {
    return Task(
      taskId: taskId ?? this.taskId,
      adminId: adminId ?? this.adminId,
      assignedDriverId: assignedDriverId ?? this.assignedDriverId,
      suggestedDriverId: suggestedDriverId ?? this.suggestedDriverId,
      taskType: taskType ?? this.taskType,
      itemName: itemName ?? this.itemName,
      vehicleRequired: vehicleRequired ?? this.vehicleRequired,
      itemSize: itemSize ?? this.itemSize,
      itemLengthCm: itemLengthCm ?? this.itemLengthCm,
      itemWidthCm: itemWidthCm ?? this.itemWidthCm,
      itemHeightCm: itemHeightCm ?? this.itemHeightCm,
      licensePlate: licensePlate ?? this.licensePlate,
      notes: notes ?? this.notes,
      pickupLocation: pickupLocation ?? this.pickupLocation,
      destinationLocation: destinationLocation ?? this.destinationLocation,
      pickupLat: pickupLat ?? this.pickupLat,
      pickupLng: pickupLng ?? this.pickupLng,
      destinationLat: destinationLat ?? this.destinationLat,
      destinationLng: destinationLng ?? this.destinationLng,
      status: status ?? this.status,
      rejectionReason: rejectionReason ?? this.rejectionReason,
      createdAt: createdAt ?? this.createdAt,
      completedAt: completedAt ?? this.completedAt,
      updatedAt: updatedAt ?? this.updatedAt,
      pickupEvidenceUrl: pickupEvidenceUrl ?? this.pickupEvidenceUrl,
      deliveryEvidenceUrl: deliveryEvidenceUrl ?? this.deliveryEvidenceUrl,
      assignedDriverName: assignedDriverName ?? this.assignedDriverName,
      suggestedDriverName: suggestedDriverName ?? this.suggestedDriverName,
      adminName: adminName ?? this.adminName,
    );
  }

  /// Replaces the address coordinates verbatim (including clearing to null).
  Task withAddressCoords({
    required double? pickupLat,
    required double? pickupLng,
    required double? destinationLat,
    required double? destinationLng,
  }) {
    return Task(
      taskId: taskId,
      adminId: adminId,
      assignedDriverId: assignedDriverId,
      suggestedDriverId: suggestedDriverId,
      taskType: taskType,
      itemName: itemName,
      vehicleRequired: vehicleRequired,
      itemSize: itemSize,
      itemLengthCm: itemLengthCm,
      itemWidthCm: itemWidthCm,
      itemHeightCm: itemHeightCm,
      licensePlate: licensePlate,
      notes: notes,
      pickupLocation: pickupLocation,
      destinationLocation: destinationLocation,
      pickupLat: pickupLat,
      pickupLng: pickupLng,
      destinationLat: destinationLat,
      destinationLng: destinationLng,
      status: status,
      rejectionReason: rejectionReason,
      createdAt: createdAt,
      completedAt: completedAt,
      updatedAt: updatedAt,
      pickupEvidenceUrl: pickupEvidenceUrl,
      deliveryEvidenceUrl: deliveryEvidenceUrl,
      assignedDriverName: assignedDriverName,
      suggestedDriverName: suggestedDriverName,
      adminName: adminName,
    );
  }

  Task clearAssignedDriver() {
    return Task(
      taskId: taskId,
      adminId: adminId,
      assignedDriverId: null,
      suggestedDriverId: suggestedDriverId,
      taskType: taskType,
      itemName: itemName,
      vehicleRequired: vehicleRequired,
      itemSize: itemSize,
      itemLengthCm: itemLengthCm,
      itemWidthCm: itemWidthCm,
      itemHeightCm: itemHeightCm,
      licensePlate: licensePlate,
      notes: notes,
      pickupLocation: pickupLocation,
      destinationLocation: destinationLocation,
      pickupLat: pickupLat,
      pickupLng: pickupLng,
      destinationLat: destinationLat,
      destinationLng: destinationLng,
      status: status,
      rejectionReason: rejectionReason,
      createdAt: createdAt,
      completedAt: completedAt,
      updatedAt: updatedAt,
      pickupEvidenceUrl: pickupEvidenceUrl,
      deliveryEvidenceUrl: deliveryEvidenceUrl,
      assignedDriverName: null,
      suggestedDriverName: suggestedDriverName,
      adminName: adminName,
    );
  }

  // Getters
  String get displayTaskType => AppConstants.displayTaskType(taskType);

  String get displayTitle {
    final name = itemName?.trim() ?? '';
    return name.isNotEmpty ? name : displayTaskType;
  }

  String get displayLicensePlate {
    final plate = licensePlate?.trim() ?? '';
    return plate.isNotEmpty ? plate : '-';
  }

  String? get formattedDimensions {
    if (itemLengthCm == null || itemWidthCm == null || itemHeightCm == null) {
      return null;
    }
    return '${_formatDimension(itemLengthCm!)} × '
        '${_formatDimension(itemWidthCm!)} × '
        '${_formatDimension(itemHeightCm!)} cm';
  }

  /// Admin's free-text note for the driver (e.g. "hubungi PIC di tujuan").
  /// Display only: it is never part of an address or navigation query.
  String? get displayNotes {
    final n = notes?.trim() ?? '';
    return n.isEmpty ? null : n;
  }

  bool get hasRejection =>
      rejectionReason != null && rejectionReason!.isNotEmpty;
  bool get isPending => status == TaskStatus.PENDING;
  bool get hasSuggestedDriver =>
      suggestedDriverId != null && suggestedDriverId!.isNotEmpty;
  bool get isActive =>
      status != TaskStatus.PENDING && status != TaskStatus.COMPLETED;
  bool get isCompleted => status == TaskStatus.COMPLETED;
}

String _formatDimension(double value) {
  if (value == value.roundToDouble()) return value.toInt().toString();
  return value.toString();
}
