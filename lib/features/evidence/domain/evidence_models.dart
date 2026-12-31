import 'package:dispatch_tracking/core/constants/enums.dart';

/// How the evidence image entered the app.
enum EvidenceSource {
  camera,
  gallery;

  String get label => this == EvidenceSource.camera ? 'Kamera' : 'Galeri';

  /// Stable value used in the durable queue manifest.
  String get storageValue => name;

  static EvidenceSource fromStorage(String? value) {
    return value == EvidenceSource.gallery.name
        ? EvidenceSource.gallery
        : EvidenceSource.camera;
  }
}

/// Where the displayed capture timestamp came from. Missing EXIF must stay
/// missing — it is never replaced by "now" and then labelled as capture time.
enum CaptureTimeSource { cameraCapture, exifOriginal, unavailable }

extension CaptureTimeSourceX on CaptureTimeSource {
  String get label {
    switch (this) {
      case CaptureTimeSource.cameraCapture:
        return 'kamera';
      case CaptureTimeSource.exifOriginal:
        return 'EXIF';
      case CaptureTimeSource.unavailable:
        return 'tidak tersedia';
    }
  }
}

/// A single location fix.
///
/// For camera evidence this is the fix obtained around the capture moment.
/// For gallery evidence [isUploadTime] is true and the fix describes the
/// upload location, never the historical photo location.
class GpsFix {
  final double latitude;
  final double longitude;
  final double? accuracyMeters;
  final DateTime? timestamp;
  final bool isUploadTime;

  const GpsFix({
    required this.latitude,
    required this.longitude,
    this.accuracyMeters,
    this.timestamp,
    this.isUploadTime = false,
  });

  bool get isValid {
    if (!latitude.isFinite || !longitude.isFinite) return false;
    if (latitude.abs() > 90 || longitude.abs() > 180) return false;
    return true;
  }

  GpsFix copyWith({bool? isUploadTime}) {
    return GpsFix(
      latitude: latitude,
      longitude: longitude,
      accuracyMeters: accuracyMeters,
      timestamp: timestamp,
      isUploadTime: isUploadTime ?? this.isUploadTime,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'latitude': latitude,
      'longitude': longitude,
      'accuracy_m': accuracyMeters,
      'timestamp': timestamp?.toIso8601String(),
      'is_upload_time': isUploadTime,
    };
  }

  static GpsFix? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final lat = (raw['latitude'] as num?)?.toDouble();
    final lng = (raw['longitude'] as num?)?.toDouble();
    if (lat == null || lng == null) return null;
    final fix = GpsFix(
      latitude: lat,
      longitude: lng,
      accuracyMeters: (raw['accuracy_m'] as num?)?.toDouble(),
      timestamp: _parseDate(raw['timestamp']),
      isUploadTime: raw['is_upload_time'] == true,
    );
    return fix.isValid ? fix : null;
  }
}

/// Honest metadata attached to a piece of evidence.
class CaptureMetadata {
  /// Capture time, or null when it is genuinely unavailable.
  final DateTime? capturedAt;
  final CaptureTimeSource captureTimeSource;

  /// Raw EXIF DateTimeOriginal text, kept for auditability.
  final String? exifDateTimeOriginal;

  /// Location of the photo itself (camera capture fix or EXIF GPS).
  final GpsFix? captureGps;

  /// Reverse-geocoded address resolved for [captureGps] at capture time.
  /// Null means the address was unavailable/loading; it is never invented.
  final String? captureAddress;

  /// Device location when evidence was enqueued for upload. This is labelled
  /// separately and never presented as the historical capture location.
  final GpsFix? uploadGps;

  final DateTime uploadTime;

  /// Accuracy target in meters. Stored with the frozen snapshot so the live
  /// overlay, confirmation, and baked watermark disclose "precision limited"
  /// using the same threshold.
  final double accuracyTargetMeters;

  const CaptureMetadata({
    required this.capturedAt,
    required this.captureTimeSource,
    this.exifDateTimeOriginal,
    this.captureGps,
    this.captureAddress,
    this.uploadGps,
    required this.uploadTime,
    this.accuracyTargetMeters = 10,
  });

  bool get hasCaptureTime => capturedAt != null;

  CaptureMetadata copyWith({
    DateTime? capturedAt,
    bool clearCapturedAt = false,
    CaptureTimeSource? captureTimeSource,
    String? exifDateTimeOriginal,
    GpsFix? captureGps,
    String? captureAddress,
    GpsFix? uploadGps,
    DateTime? uploadTime,
    double? accuracyTargetMeters,
  }) {
    return CaptureMetadata(
      capturedAt: clearCapturedAt ? null : (capturedAt ?? this.capturedAt),
      captureTimeSource: captureTimeSource ?? this.captureTimeSource,
      exifDateTimeOriginal: exifDateTimeOriginal ?? this.exifDateTimeOriginal,
      captureGps: captureGps ?? this.captureGps,
      captureAddress: captureAddress ?? this.captureAddress,
      uploadGps: uploadGps ?? this.uploadGps,
      uploadTime: uploadTime ?? this.uploadTime,
      accuracyTargetMeters: accuracyTargetMeters ?? this.accuracyTargetMeters,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'captured_at': capturedAt?.toIso8601String(),
      'capture_time_source': captureTimeSource.name,
      'exif_datetime_original': exifDateTimeOriginal,
      'capture_gps': captureGps?.toJson(),
      'capture_address': captureAddress,
      'upload_gps': uploadGps?.toJson(),
      'upload_time': uploadTime.toIso8601String(),
      'accuracy_target_m': accuracyTargetMeters,
    };
  }

  static CaptureMetadata fromJson(Object? raw) {
    final map = raw is Map ? raw : const {};
    final source = CaptureTimeSource.values.firstWhere(
      (value) => value.name == map['capture_time_source'],
      orElse: () => CaptureTimeSource.unavailable,
    );
    return CaptureMetadata(
      capturedAt: _parseDate(map['captured_at']),
      captureTimeSource: source,
      exifDateTimeOriginal: map['exif_datetime_original'] as String?,
      captureGps: GpsFix.fromJson(map['capture_gps']),
      captureAddress: map['capture_address'] as String?,
      uploadGps: GpsFix.fromJson(map['upload_gps']),
      uploadTime: _parseDate(map['upload_time']) ?? DateTime.now(),
      accuracyTargetMeters:
          (map['accuracy_target_m'] as num?)?.toDouble() ?? 10,
    );
  }

  /// Metadata for a camera capture: capture time and fix are known by the app.
  factory CaptureMetadata.camera({
    required DateTime capturedAt,
    required DateTime uploadTime,
    GpsFix? captureGps,
    String? captureAddress,
    double accuracyTargetMeters = 10,
  }) {
    return CaptureMetadata(
      capturedAt: capturedAt,
      captureTimeSource: CaptureTimeSource.cameraCapture,
      captureGps: captureGps,
      captureAddress: captureAddress,
      uploadGps: null,
      uploadTime: uploadTime,
      accuracyTargetMeters: accuracyTargetMeters,
    );
  }

  /// Metadata for gallery selection. Capture time/GPS are intentionally
  /// absent until EXIF is read; [uploadGps] is always labelled upload-time.
  factory CaptureMetadata.gallery({
    required DateTime uploadTime,
    GpsFix? uploadGps,
    double accuracyTargetMeters = 10,
  }) {
    return CaptureMetadata(
      capturedAt: null,
      captureTimeSource: CaptureTimeSource.unavailable,
      captureGps: null,
      uploadGps: uploadGps,
      uploadTime: uploadTime,
      accuracyTargetMeters: accuracyTargetMeters,
    );
  }
}

/// Lifecycle of one queued evidence item.
enum EvidenceQueueStatus {
  captured,
  pendingUpload,
  uploading,
  uploaded,
  verifying,
  pendingCommit,
  completed,
  retryableError,
  permanentError,
  conflict;

  bool get isTerminal =>
      this == EvidenceQueueStatus.completed ||
      this == EvidenceQueueStatus.permanentError ||
      this == EvidenceQueueStatus.conflict;

  bool get isPending => !isTerminal;

  bool get isRetryable => this == EvidenceQueueStatus.retryableError;

  String get label {
    switch (this) {
      case EvidenceQueueStatus.captured:
        return 'Foto tersimpan';
      case EvidenceQueueStatus.pendingUpload:
        return 'Menunggu sinyal';
      case EvidenceQueueStatus.uploading:
        return 'Mengirim foto...';
      case EvidenceQueueStatus.uploaded:
        return 'Foto terkirim';
      case EvidenceQueueStatus.verifying:
        return 'Memeriksa foto...';
      case EvidenceQueueStatus.pendingCommit:
        return 'Memperbarui status...';
      case EvidenceQueueStatus.completed:
        return 'Selesai';
      case EvidenceQueueStatus.retryableError:
        return 'Belum terkirim';
      case EvidenceQueueStatus.permanentError:
        return 'Gagal, hubungi admin';
      case EvidenceQueueStatus.conflict:
        return 'Status tugas berubah';
    }
  }

  static EvidenceQueueStatus fromStorage(String? value) {
    return EvidenceQueueStatus.values.firstWhere(
      (status) => status.name == value,
      orElse: () => EvidenceQueueStatus.pendingUpload,
    );
  }
}

/// Durable record of one evidence capture waiting to be committed.
///
/// Never contains access tokens or other credentials.
class QueuedEvidence {
  final String id;
  final String taskId;
  final String driverId;
  final String driverName;
  final EvidenceType evidenceType;
  final EvidenceSource source;

  /// App-private path of the processed, watermarked JPEG that is uploaded.
  final String localPath;

  /// Original source bytes kept until synchronization is confirmed.
  final String? originalPath;

  final String mimeType;
  final int sizeBytes;
  final String sha256;
  final String objectPath;
  final int width;
  final int height;

  final CaptureMetadata metadata;
  final EvidenceQueueStatus status;
  final int attempts;
  final DateTime? lastAttemptAt;
  final String? lastError;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// Status the task must be in before this evidence may be committed.
  final TaskStatus expectedStatus;

  /// Status the evidence is tied to (the status the transition reaches).
  final TaskStatus targetStatus;

  const QueuedEvidence({
    required this.id,
    required this.taskId,
    required this.driverId,
    required this.driverName,
    required this.evidenceType,
    required this.source,
    required this.localPath,
    this.originalPath,
    required this.mimeType,
    required this.sizeBytes,
    required this.sha256,
    required this.objectPath,
    required this.width,
    required this.height,
    required this.metadata,
    required this.status,
    required this.attempts,
    this.lastAttemptAt,
    this.lastError,
    required this.createdAt,
    required this.updatedAt,
    required this.expectedStatus,
    required this.targetStatus,
  });

  static const Object _unset = Object();

  QueuedEvidence copyWith({
    String? localPath,
    Object? originalPath = _unset,
    EvidenceQueueStatus? status,
    int? attempts,
    Object? lastAttemptAt = _unset,
    Object? lastError = _unset,
    DateTime? updatedAt,
    int? sizeBytes,
    int? width,
    int? height,
    CaptureMetadata? metadata,
  }) {
    return QueuedEvidence(
      id: id,
      taskId: taskId,
      driverId: driverId,
      driverName: driverName,
      evidenceType: evidenceType,
      source: source,
      localPath: localPath ?? this.localPath,
      originalPath: identical(originalPath, _unset)
          ? this.originalPath
          : originalPath as String?,
      mimeType: mimeType,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      sha256: sha256,
      objectPath: objectPath,
      width: width ?? this.width,
      height: height ?? this.height,
      metadata: metadata ?? this.metadata,
      status: status ?? this.status,
      attempts: attempts ?? this.attempts,
      lastAttemptAt: identical(lastAttemptAt, _unset)
          ? this.lastAttemptAt
          : lastAttemptAt as DateTime?,
      lastError: identical(lastError, _unset)
          ? this.lastError
          : lastError as String?,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      expectedStatus: expectedStatus,
      targetStatus: targetStatus,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'task_id': taskId,
      'driver_id': driverId,
      'driver_name': driverName,
      'evidence_type': evidenceType.name,
      'source': source.storageValue,
      'local_path': localPath,
      'original_path': originalPath,
      'mime_type': mimeType,
      'size_bytes': sizeBytes,
      'sha256': sha256,
      'object_path': objectPath,
      'width': width,
      'height': height,
      'metadata': metadata.toJson(),
      'status': status.name,
      'attempts': attempts,
      'last_attempt_at': lastAttemptAt?.toIso8601String(),
      'last_error': lastError,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
      'expected_status': expectedStatus.name,
      'target_status': targetStatus.name,
    };
  }

  static QueuedEvidence? fromJson(Object? raw) {
    if (raw is! Map) return null;
    try {
      final id = raw['id'] as String?;
      final taskId = raw['task_id'] as String?;
      final driverId = raw['driver_id'] as String?;
      final localPath = raw['local_path'] as String?;
      final objectPath = raw['object_path'] as String?;
      if (id == null ||
          id.isEmpty ||
          taskId == null ||
          driverId == null ||
          localPath == null ||
          objectPath == null) {
        return null;
      }
      return QueuedEvidence(
        id: id,
        taskId: taskId,
        driverId: driverId,
        driverName: (raw['driver_name'] as String?) ?? '',
        evidenceType: EvidenceType.fromString(
          (raw['evidence_type'] as String?) ?? 'PICKUP',
        ),
        source: EvidenceSource.fromStorage(raw['source'] as String?),
        localPath: localPath,
        originalPath: raw['original_path'] as String?,
        mimeType: (raw['mime_type'] as String?) ?? 'application/octet-stream',
        sizeBytes: (raw['size_bytes'] as num?)?.toInt() ?? 0,
        sha256: (raw['sha256'] as String?) ?? '',
        objectPath: objectPath,
        width: (raw['width'] as num?)?.toInt() ?? 0,
        height: (raw['height'] as num?)?.toInt() ?? 0,
        metadata: CaptureMetadata.fromJson(raw['metadata']),
        status: EvidenceQueueStatus.fromStorage(raw['status'] as String?),
        attempts: (raw['attempts'] as num?)?.toInt() ?? 0,
        lastAttemptAt: _parseDate(raw['last_attempt_at']),
        lastError: raw['last_error'] as String?,
        createdAt: _parseDate(raw['created_at']) ?? DateTime.now(),
        updatedAt: _parseDate(raw['updated_at']) ?? DateTime.now(),
        expectedStatus: TaskStatus.fromString(
          (raw['expected_status'] as String?) ?? 'ACCEPTED',
        ),
        targetStatus: TaskStatus.fromString(
          (raw['target_status'] as String?) ?? 'PICKED_UP',
        ),
      );
    } catch (_) {
      return null;
    }
  }
}

DateTime? _parseDate(Object? raw) {
  if (raw is! String || raw.isEmpty) return null;
  return DateTime.tryParse(raw);
}
