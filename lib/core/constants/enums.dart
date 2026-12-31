/// Task status enum — single source of truth.
/// NEVER add driver-specific variants like PENDING_D1, PENDING_D2.
enum TaskStatus {
  PENDING,
  ACCEPTED,
  ON_THE_WAY,
  PICKED_UP,
  COMPLETED;

  String get displayName {
    switch (this) {
      case TaskStatus.PENDING:
        return 'Menunggu';
      case TaskStatus.ACCEPTED:
        return 'Diterima';
      case TaskStatus.ON_THE_WAY:
        return 'Dalam Perjalanan';
      case TaskStatus.PICKED_UP:
        return 'Barang Sudah Diambil';
      case TaskStatus.COMPLETED:
        return 'Selesai';
    }
  }

  /// Returns the next valid status in the lifecycle, or null if terminal.
  TaskStatus? get nextStatus {
    switch (this) {
      case TaskStatus.PENDING:
        return TaskStatus.ACCEPTED;
      case TaskStatus.ACCEPTED:
        return TaskStatus.ON_THE_WAY;
      case TaskStatus.ON_THE_WAY:
        return TaskStatus.PICKED_UP;
      case TaskStatus.PICKED_UP:
        return TaskStatus.COMPLETED;
      case TaskStatus.COMPLETED:
        return null;
    }
  }

  /// Checks whether transitioning from this status to [target] is valid.
  bool canTransitionTo(TaskStatus target) {
    return nextStatus == target;
  }

  static TaskStatus fromString(String value) {
    return TaskStatus.values.firstWhere(
      (e) => e.name == value,
      orElse: () => TaskStatus.PENDING,
    );
  }
}

/// User role enum.
enum UserRole {
  ADMIN,
  DRIVER;

  String get displayName {
    switch (this) {
      case UserRole.ADMIN:
        return 'Admin';
      case UserRole.DRIVER:
        return 'Driver';
    }
  }

  static UserRole fromString(String value) {
    return UserRole.values.firstWhere(
      (e) => e.name == value,
      orElse: () => UserRole.DRIVER,
    );
  }
}

/// Task history action types — audit trail events.
/// Names MUST match the PostgreSQL `task_action` enum exactly.
enum TaskAction {
  TASK_CREATED,
  ASSIGNED,
  TASK_REJECTED,
  REPLACEMENT_SUGGESTED,
  TASK_REASSIGNED,
  TASK_ACCEPTED,
  STATUS_UPDATED,
  TASK_COMPLETED,
  PICKUP_PROOF,
  DELIVERY_PROOF;

  String get displayName {
    switch (this) {
      case TaskAction.TASK_CREATED:
        return 'Tugas Dibuat';
      case TaskAction.ASSIGNED:
        return 'Ditugaskan';
      case TaskAction.TASK_REJECTED:
        return 'Ditolak';
      case TaskAction.REPLACEMENT_SUGGESTED:
        return 'Driver Pengganti Diusulkan';
      case TaskAction.TASK_REASSIGNED:
        return 'Dipindah ke Driver Lain';
      case TaskAction.TASK_ACCEPTED:
        return 'Diterima';
      case TaskAction.STATUS_UPDATED:
        return 'Status Diubah';
      case TaskAction.TASK_COMPLETED:
        return 'Selesai';
      case TaskAction.PICKUP_PROOF:
        return 'Foto Ambil Barang Dikirim';
      case TaskAction.DELIVERY_PROOF:
        return 'Foto Serah Terima Dikirim';
    }
  }

  static TaskAction fromString(String value) {
    return TaskAction.values.firstWhere(
      (e) => e.name == value,
      orElse: () => TaskAction.TASK_CREATED,
    );
  }
}

/// Photo evidence kind. Names MUST match the `task_evidence.evidence_type`
/// CHECK constraint exactly, and are also used as the storage object filename.
enum EvidenceType {
  PICKUP,
  DELIVERY;

  /// The status that this evidence is required for.
  TaskStatus get requiredFor {
    switch (this) {
      case EvidenceType.PICKUP:
        return TaskStatus.PICKED_UP;
      case EvidenceType.DELIVERY:
        return TaskStatus.COMPLETED;
    }
  }

  String get displayName {
    switch (this) {
      case EvidenceType.PICKUP:
        return 'Foto Ambil Barang';
      case EvidenceType.DELIVERY:
        return 'Foto Serah Terima';
    }
  }

  /// Storage object filename stem — lower case, matches the path convention
  /// `{task_id}/{evidence_type}.{ext}` enforced by the storage RLS policies.
  String get storageStem => name.toLowerCase();

  /// The evidence kind a transition to [status] requires, or null when the
  /// transition carries no photo requirement.
  static EvidenceType? requiredForStatus(TaskStatus status) {
    switch (status) {
      case TaskStatus.PICKED_UP:
        return EvidenceType.PICKUP;
      case TaskStatus.COMPLETED:
        return EvidenceType.DELIVERY;
      case TaskStatus.PENDING:
      case TaskStatus.ACCEPTED:
      case TaskStatus.ON_THE_WAY:
        return null;
    }
  }

  static EvidenceType fromString(String value) {
    return EvidenceType.values.firstWhere(
      (e) => e.name == value,
      orElse: () => EvidenceType.PICKUP,
    );
  }
}
