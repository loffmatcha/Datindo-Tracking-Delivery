import 'package:flutter/foundation.dart' show visibleForTesting;

import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:dispatch_tracking/core/constants/enums.dart';
import 'package:dispatch_tracking/core/errors/result.dart';
import 'package:dispatch_tracking/features/evidence/data/evidence_remote_store.dart';
import 'package:dispatch_tracking/features/tasks/domain/task_model.dart';

/// Repository for task operations (Supabase).
///
/// ARCHITECTURE — read this before changing a mutation:
///
///   USER ACTION
///     → upload evidence to Storage (only when the transition needs it)
///     → ONE server-side atomic RPC (validate + UPDATE + INSERT history + COMMIT)
///     → return the COMMITTED row → UI shows success
///
/// Notifications (FCM) and Realtime are SIDE EFFECTS driven by database
/// triggers. They are never awaited here and their failure never turns a
/// committed mutation into a reported error.
///
/// Every mutation returns `Result<Task>` carrying the row the server actually
/// committed, so the UI never has to wait for — or trust — a Realtime echo to
/// learn what happened.
class TaskRepository implements EvidenceRemoteStore {
  final SupabaseClient _supabase;

  TaskRepository({SupabaseClient? supabase})
    : _supabase = supabase ?? Supabase.instance.client;

  /// Private bucket. Objects are addressed as `{task_id}/{evidence_type}.{ext}`.
  static const String evidenceBucket = 'task_evidence';

  /// Signed URLs are short-lived; the bucket is never public.
  static const int evidenceUrlTtlSeconds = 3600;

  /// Marker returned when storage reports that the deterministic object path
  /// already exists. The queue re-lists and reconciles instead of overwriting.
  static const String evidenceAlreadyExistsCode =
      EvidenceResultCodes.alreadyExists;

  /// Marker returned when the session is missing or not authorised.
  static const String evidenceUnauthorizedCode =
      EvidenceResultCodes.unauthorized;

  /// Marker for a transport/unknown failure with no server error body.
  static const String networkErrorCode = 'NETWORK_ERROR';

  // ──────────────────────────────────────────────────────────────────
  // Task CRUD
  // ──────────────────────────────────────────────────────────────────

  /// Create a new task, its TASK_CREATED history and (optionally) its
  /// ASSIGNED history in a single transaction.
  Future<Result<Task>> createTask({
    required String taskType,
    required String itemName,
    required String vehicleRequired,
    required String itemSize,
    required String pickupLocation,
    required String destinationLocation,
    required String licensePlate,
    String? assignedDriverId,
    double? itemLengthCm,
    double? itemWidthCm,
    double? itemHeightCm,
    String? notes,
    double? pickupLat,
    double? pickupLng,
    double? destinationLat,
    double? destinationLng,
  }) async {
    try {
      final row = await _supabase.rpc(
        'create_task_atomic_v3',
        params: buildCreateTaskParams(
          taskType: taskType,
          itemName: itemName,
          vehicleRequired: vehicleRequired,
          itemSize: itemSize,
          pickupLocation: pickupLocation,
          destinationLocation: destinationLocation,
          licensePlate: licensePlate,
          assignedDriverId: assignedDriverId,
          itemLengthCm: itemLengthCm,
          itemWidthCm: itemWidthCm,
          itemHeightCm: itemHeightCm,
          notes: notes,
        ),
      );
      var task = Task.fromJson(_asRow(row));
      if (pickupLat != null ||
          pickupLng != null ||
          destinationLat != null ||
          destinationLng != null) {
        try {
          await _updateTaskCoordinates(
            task.taskId,
            pickupLat: pickupLat,
            pickupLng: pickupLng,
            destinationLat: destinationLat,
            destinationLng: destinationLng,
          );
          task = task.withAddressCoords(
            pickupLat: pickupLat,
            pickupLng: pickupLng,
            destinationLat: destinationLat,
            destinationLng: destinationLng,
          );
        } catch (_) {
          // The task itself was already committed; coordinates are auxiliary.
          // Do not turn a successful creation into a failure.
        }
      }
      return Result.success(task);
    } catch (e) {
      return Result.failure(_mapError(e, fallback: 'Gagal membuat tugas.'));
    }
  }

  /// Stores the optional map-picked coordinates. The atomic RPCs are kept
  /// unchanged; admin RLS already permits updating own task rows.
  Future<void> _updateTaskCoordinates(
    String taskId, {
    required double? pickupLat,
    required double? pickupLng,
    required double? destinationLat,
    required double? destinationLng,
  }) async {
    await _supabase
        .from('tasks')
        .update({
          'pickup_lat': pickupLat,
          'pickup_lng': pickupLng,
          'destination_lat': destinationLat,
          'destination_lng': destinationLng,
        })
        .eq('id', taskId);
  }

  /// Exact parameter map for `create_task_atomic_v2`.
  ///
  /// Kept pure so tests can assert the RPC contract without a network client.
  /// The server re-validates and normalizes; this only fixes the parameter
  /// names and applies the same trim/uppercase rule to the task plate.
  @visibleForTesting
  static Map<String, dynamic> buildCreateTaskParams({
    required String taskType,
    required String itemName,
    required String vehicleRequired,
    required String itemSize,
    required String pickupLocation,
    required String destinationLocation,
    required String licensePlate,
    String? assignedDriverId,
    double? itemLengthCm,
    double? itemWidthCm,
    double? itemHeightCm,
    String? notes,
  }) {
    final cleanNotes = notes?.trim() ?? '';
    return {
      'p_task_type': taskType.trim(),
      'p_item_name': itemName.trim(),
      'p_vehicle_required': vehicleRequired.trim(),
      'p_item_size': itemSize.trim(),
      'p_pickup_location': pickupLocation.trim(),
      'p_destination_location': destinationLocation.trim(),
      'p_license_plate': licensePlate.trim().toUpperCase(),
      'p_assigned_driver_id': assignedDriverId,
      'p_item_length_cm': itemLengthCm,
      'p_item_width_cm': itemWidthCm,
      'p_item_height_cm': itemHeightCm,
      if (cleanNotes.isNotEmpty) 'p_notes': cleanNotes,
    };
  }

  /// Admin edits the details of a task the driver has NOT accepted yet
  /// (status PENDING). Validation (admin-only, still PENDING, required
  /// fields) is re-checked by `update_task_details_atomic` on the server.
  Future<Result<Task>> updateTaskDetails({
    required String taskId,
    required String taskType,
    required String itemName,
    required String vehicleRequired,
    required String itemSize,
    required String pickupLocation,
    required String destinationLocation,
    required String licensePlate,
    double? itemLengthCm,
    double? itemWidthCm,
    double? itemHeightCm,
    String? notes,
    double? pickupLat,
    double? pickupLng,
    double? destinationLat,
    double? destinationLng,
  }) async {
    try {
      final row = await _supabase.rpc(
        'update_task_details_atomic',
        params: {
          'p_task_id': taskId,
          'p_task_type': taskType.trim(),
          'p_item_name': itemName.trim(),
          'p_vehicle_required': vehicleRequired.trim(),
          'p_item_size': itemSize.trim(),
          'p_pickup_location': pickupLocation.trim(),
          'p_destination_location': destinationLocation.trim(),
          'p_license_plate': licensePlate.trim().toUpperCase(),
          'p_item_length_cm': itemLengthCm,
          'p_item_width_cm': itemWidthCm,
          'p_item_height_cm': itemHeightCm,
          // Always sent so that clearing the note really clears it.
          'p_notes': (notes ?? '').trim(),
        },
      );
      final task = Task.fromJson(_asRow(row));
      try {
        await _updateTaskCoordinates(
          taskId,
          pickupLat: pickupLat,
          pickupLng: pickupLng,
          destinationLat: destinationLat,
          destinationLng: destinationLng,
        );
        return Result.success(
          task.withAddressCoords(
            pickupLat: pickupLat,
            pickupLng: pickupLng,
            destinationLat: destinationLat,
            destinationLng: destinationLng,
          ),
        );
      } catch (_) {
        // Details were saved; coordinate update failure is surfaced via the
        // unchanged row rather than failing the whole save.
        return Result.success(task);
      }
    } catch (e) {
      return Result.failure(_mapError(e, fallback: 'Gagal menyimpan perubahan tugas.'));
    }
  }

  /// Get all tasks (one-shot).
  Future<Result<List<Task>>> getAllTasks() async {
    try {
      final response = await _supabase
          .from('tasks')
          .select()
          .order('created_at', ascending: false);
      return Result.success(
        response.map((item) => Task.fromJson(item)).toList(),
      );
    } catch (e) {
      _log('getAllTasks', e);
      return Result.failure('Gagal memuat daftar tugas.');
    }
  }

  /// Get all tasks (for Admin).
  Stream<List<Task>> getAllTasksStream() {
    return _supabase
        .from('tasks')
        .stream(primaryKey: ['id'])
        .order('created_at', ascending: false)
        .map((list) => list.map((item) => Task.fromJson(item)).toList());
  }

  /// Get tasks assigned to a specific driver (one-shot).
  Future<Result<List<Task>>> getDriverTasks(String driverId) async {
    try {
      final response = await _supabase
          .from('tasks')
          .select()
          .eq('assigned_driver_id', driverId)
          .order('created_at', ascending: false);
      return Result.success(
        response.map((item) => Task.fromJson(item)).toList(),
      );
    } catch (e) {
      _log('getDriverTasks', e);
      return Result.failure('Gagal memuat daftar tugas.');
    }
  }

  /// Get tasks assigned to a specific driver.
  Stream<List<Task>> getDriverTasksStream(String driverId) {
    return _supabase
        .from('tasks')
        .stream(primaryKey: ['id'])
        .eq('assigned_driver_id', driverId)
        .order('created_at', ascending: false)
        .map((list) => list.map((item) => Task.fromJson(item)).toList());
  }

  /// Get a single task.
  @override
  Future<Result<Task>> getTask(String taskId) async {
    try {
      final response = await _supabase
          .from('tasks')
          .select(
            '*, admin:admin_id(name), '
            'assigned_driver:assigned_driver_id(users(name)), '
            'suggested_driver:suggested_driver_id(users(name))',
          )
          .eq('id', taskId)
          .maybeSingle();
      if (response == null) {
        return Result.failure('Tugas tidak ditemukan.');
      }
      return Result.success(Task.fromJson(response));
    } catch (e) {
      _log('getTask', e);
      return Result.failure('Gagal memuat tugas.');
    }
  }

  /// Stream a single task for realtime updates.
  ///
  /// This is a LISTENER only. It must never be the source of truth for whether
  /// a mutation succeeded — the RPC response is.
  Stream<Task?> getTaskStream(String taskId) {
    return _supabase
        .from('tasks')
        .stream(primaryKey: ['id'])
        .eq('id', taskId)
        .map((list) => list.isEmpty ? null : Task.fromJson(list.first));
  }

  // ──────────────────────────────────────────────────────────────────
  // Evidence (Supabase Storage — private bucket)
  // ──────────────────────────────────────────────────────────────────

  /// Upload a photo and return its **storage path** (not a URL — the bucket is
  /// private, so a URL has to be signed on demand).
  ///
  /// The path is deterministic per (task, kind), so a retry overwrites the
  /// previous object instead of leaving orphans behind. Storage RLS only lets
  /// a driver write under a folder named after a task they are assigned to.
  Future<Result<String>> uploadEvidence({
    required XFile photo,
    required String taskId,
    required EvidenceType type,
  }) async {
    try {
      final objectPath = buildEvidencePath(taskId, type, photo.path);
      final bytes = await photo.readAsBytes();

      await _supabase.storage
          .from(evidenceBucket)
          .uploadBinary(
            objectPath,
            bytes,
            fileOptions: FileOptions(
              upsert: true,
              contentType: contentTypeForPath(objectPath),
            ),
          );

      return Result.success(objectPath);
    } on StorageException catch (e) {
      _log('uploadEvidence(storage)', e);
      return Result.failure(
        'Gagal mengunggah foto bukti. Periksa koneksi dan coba lagi.',
      );
    } catch (e) {
      _log('uploadEvidence', e);
      return Result.failure('Gagal mengunggah foto bukti.');
    }
  }

  /// Builds the canonical object path `{task_id}/{evidence_type}.{ext}`.
  ///
  /// Storage RLS parses the leading folder as a task id, so the path shape is
  /// part of the security model — not a cosmetic choice. Anything that is not
  /// a plain 1-4 character alphanumeric extension is replaced with `jpg`, which
  /// also stops a crafted filename from smuggling separators into the path.
  @visibleForTesting
  static String buildEvidencePath(
    String taskId,
    EvidenceType type,
    String sourcePath,
  ) {
    final fileName = sourcePath.split(RegExp(r'[/\\]')).last;
    final dot = fileName.lastIndexOf('.');
    var ext = dot > 0 ? fileName.substring(dot + 1).toLowerCase() : '';
    if (!RegExp(r'^[a-z0-9]{1,4}$').hasMatch(ext)) {
      ext = 'jpg';
    }
    return '$taskId/${type.storageStem}.$ext';
  }

  /// Resolves a stored evidence path into a short-lived signed URL so a
  /// private-bucket object can be rendered.
  Future<String?> getEvidenceSignedUrl(String storagePath) async {
    if (storagePath.isEmpty) return null;
    // Already a full URL (legacy rows) — nothing to sign.
    if (storagePath.startsWith('http')) return storagePath;
    try {
      return await _supabase.storage
          .from(evidenceBucket)
          .createSignedUrl(storagePath, evidenceUrlTtlSeconds);
    } catch (e) {
      _log('getEvidenceSignedUrl', e);
      return null;
    }
  }

  // ──────────────────────────────────────────────────────────────────
  // Evidence remote store (Phase 4 queue)
  // ──────────────────────────────────────────────────────────────────

  /// Lists the objects directly under a task's storage folder.
  ///
  /// This is a client-side pre-check only. The authoritative existence,
  /// ownership and MIME validation happens in the RPC (see
  /// `supabase/patch_evidence_object_guard.sql`).
  @override
  Future<Result<List<StorageObjectInfo>>> listEvidenceObjects(
    String taskId,
  ) async {
    try {
      final files = await _supabase.storage
          .from(evidenceBucket)
          .list(path: taskId);
      return Result.success(
        files.map((file) {
          final metadata = file.metadata;
          return StorageObjectInfo(
            name: file.name,
            sizeBytes: (metadata?['size'] as num?)?.toInt(),
            mimeType: metadata?['mimetype'] as String?,
            ownerId: file.owner,
            updatedAt: DateTime.tryParse(file.updatedAt ?? ''),
          );
        }).toList(),
      );
    } catch (e) {
      _log('listEvidenceObjects', e);
      return Result.failure('Gagal memeriksa objek bukti di penyimpanan.');
    }
  }

  /// Uploads already-validated bytes to a deterministic object path.
  ///
  /// Callers choose [upsert] explicitly. The queue uses `false` so an accepted
  /// object is never silently replaced; a duplicate is reconciled by listing.
  @override
  Future<Result<void>> uploadEvidenceBytes({
    required String objectPath,
    required Uint8List bytes,
    required String contentType,
    required bool upsert,
  }) async {
    try {
      await _supabase.storage
          .from(evidenceBucket)
          .uploadBinary(
            objectPath,
            bytes,
            fileOptions: FileOptions(upsert: upsert, contentType: contentType),
          );
      return Result.success(null);
    } on StorageException catch (e) {
      _log('uploadEvidenceBytes(storage)', e);
      final status = e.statusCode;
      final text = '${e.message} ${e.error ?? ''}'.toLowerCase();
      if (status == '409' ||
          text.contains('already exists') ||
          text.contains('duplicate')) {
        return Result.failure(evidenceAlreadyExistsCode);
      }
      if (status == '401' ||
          status == '403' ||
          text.contains('jwt') ||
          text.contains('unauthorized')) {
        return Result.failure(evidenceUnauthorizedCode);
      }
      return Result.failure(
        'Gagal mengunggah foto bukti. Periksa koneksi dan coba lagi.',
      );
    } catch (e) {
      _log('uploadEvidenceBytes', e);
      return Result.failure('Gagal mengunggah foto bukti.');
    }
  }

  /// Runs the existing atomic status RPC with an evidence path.
  ///
  /// The server derives the actor from the JWT and re-validates the Storage
  /// object; this method adds no client-side authority.
  ///
  /// Unlike [updateTaskStatus], this returns the RAW server error code so the
  /// queue can distinguish a missing object, an ownership mismatch, a
  /// reassignment, and a transport failure. The UI never displays the raw code.
  @override
  Future<Result<Task>> commitEvidenceTransition({
    required String taskId,
    required TaskStatus newStatus,
    required EvidenceType evidenceType,
    required String evidencePath,
  }) async {
    try {
      final row = await _supabase.rpc(
        'update_task_status_atomic',
        params: {
          'p_task_id': taskId,
          'p_new_status': newStatus.name,
          'p_evidence_type': evidenceType.name,
          'p_file_path': evidencePath,
          'p_reason': null,
        },
      );
      return Result.success(Task.fromJson(_asRow(row)));
    } on PostgrestException catch (e) {
      final details = '${e.message} ${e.details ?? ''}';
      return Result.failure(details.isEmpty ? networkErrorCode : details);
    } catch (e) {
      _log('commitEvidenceTransition', e);
      return Result.failure(networkErrorCode);
    }
  }

  static String contentTypeForPath(String objectPath) {
    final lower = objectPath.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.heic')) return 'image/heic';
    return 'image/jpeg';
  }

  // ──────────────────────────────────────────────────────────────────
  // Mutations — all atomic, all server-validated
  // ──────────────────────────────────────────────────────────────────

  /// Driver accepts an assigned task. PENDING → ACCEPTED.
  Future<Result<Task>> acceptTask({required String taskId}) {
    return _transition(taskId: taskId, newStatus: TaskStatus.ACCEPTED);
  }

  /// Driver rejects a task (PENDING only) with a mandatory reason.
  Future<Result<Task>> rejectTask({
    required String taskId,
    required String reason,
    String? suggestedDriverId,
  }) async {
    try {
      final row = await _supabase.rpc(
        'reject_task_atomic',
        params: {
          'p_task_id': taskId,
          'p_reason': reason,
          'p_suggested_driver_id': suggestedDriverId,
        },
      );
      return Result.success(Task.fromJson(_asRow(row)));
    } catch (e) {
      return Result.failure(_mapError(e, fallback: 'Gagal menolak tugas.'));
    }
  }

  /// Admin assigns or reassigns a driver. Admin-only, enforced server-side.
  Future<Result<Task>> assignTask({
    required String taskId,
    required String newDriverId,
  }) async {
    try {
      final row = await _supabase.rpc(
        'assign_task_atomic',
        params: {'p_task_id': taskId, 'p_new_driver_id': newDriverId},
      );
      return Result.success(Task.fromJson(_asRow(row)));
    } catch (e) {
      return Result.failure(_mapError(e, fallback: 'Gagal mengalihkan tugas.'));
    }
  }

  /// Advance a task to [newStatus].
  ///
  /// PICKED_UP and COMPLETED require a photo. The photo is uploaded BEFORE the
  /// status RPC, and a failed upload aborts the whole operation — the status
  /// can never advance without evidence. The server re-checks the same rule,
  /// so a client that skips this gate still cannot commit the transition.
  Future<Result<Task>> updateTaskStatus({
    required String taskId,
    required TaskStatus newStatus,
    XFile? evidence,
  }) async {
    final requiredEvidence = EvidenceType.requiredForStatus(newStatus);

    // Fail fast, before touching the network or the database.
    if (requiredEvidence != null && evidence == null) {
      return Result.failure(
        'Foto ${requiredEvidence.displayName.toLowerCase()} wajib diunggah '
        'sebelum status dapat diubah ke ${newStatus.displayName}.',
      );
    }

    String? evidencePath;
    if (requiredEvidence != null && evidence != null) {
      final upload = await uploadEvidence(
        photo: evidence,
        taskId: taskId,
        type: requiredEvidence,
      );
      if (upload.isFailure) {
        // Evidence upload failed → the status transition must NOT happen.
        return Result.failure(upload.error!);
      }
      evidencePath = upload.data;
    }

    return _transition(
      taskId: taskId,
      newStatus: newStatus,
      evidenceType: requiredEvidence,
      evidencePath: evidencePath,
    );
  }

  /// Single atomic RPC call. Validation, UPDATE and history INSERT all happen
  /// inside one server-side transaction; the returned row is post-COMMIT.
  Future<Result<Task>> _transition({
    required String taskId,
    required TaskStatus newStatus,
    EvidenceType? evidenceType,
    String? evidencePath,
  }) async {
    try {
      final row = await _supabase.rpc(
        'update_task_status_atomic',
        params: {
          'p_task_id': taskId,
          'p_new_status': newStatus.name,
          'p_evidence_type': evidenceType?.name,
          'p_file_path': evidencePath,
          'p_reason': null,
        },
      );
      // The caller's driver id is deliberately NOT a parameter: the server
      // derives the actor from the JWT, so it cannot be spoofed.
      return Result.success(Task.fromJson(_asRow(row)));
    } catch (e) {
      return Result.failure(
        _mapError(e, fallback: 'Gagal memperbarui status tugas.'),
      );
    }
  }

  /// Pending tasks that carry a rejection reason (one-shot).
  Future<Result<List<Task>>> getTasksWithRejection() async {
    try {
      final response = await _supabase
          .from('tasks')
          .select()
          .eq('status', TaskStatus.PENDING.name)
          .order('updated_at', ascending: false);
      return Result.success(
        response
            .map((item) => Task.fromJson(item))
            .where((task) => task.hasRejection)
            .toList(),
      );
    } catch (e) {
      _log('getTasksWithRejection', e);
      return Result.failure('Gagal memuat daftar tugas.');
    }
  }

  /// Pending tasks that carry a rejection reason (Admin dashboard).
  Stream<List<Task>> getTasksWithRejectionStream() {
    return _supabase
        .from('tasks')
        .stream(primaryKey: ['id'])
        .eq('status', TaskStatus.PENDING.name)
        .order('updated_at', ascending: false)
        .map(
          (list) => list
              .map((item) => Task.fromJson(item))
              .where((task) => task.hasRejection)
              .toList(),
        );
  }

  // ──────────────────────────────────────────────────────────────────
  // Internals
  // ──────────────────────────────────────────────────────────────────

  /// A scalar-composite RPC returns one JSON object; tolerate list-wrapped
  /// shapes too so a PostgREST version difference cannot break the client.
  static Map<String, dynamic> _asRow(dynamic response) {
    if (response is Map<String, dynamic>) return response;
    if (response is List && response.isNotEmpty) {
      return Map<String, dynamic>.from(response.first as Map);
    }
    throw const FormatException('RPC returned no task row');
  }

  /// Translates the server's machine-readable error codes into user-facing
  /// Indonesian. The RPCs raise bare codes (`EVIDENCE_REQUIRED_PICKUP`) so the
  /// mapping stays stable even if the message text is changed.
  static String _mapError(Object error, {required String fallback}) {
    if (error is PostgrestException) {
      final message = '${error.message} ${error.details ?? ''}';
      const known = <String, String>{
        'UNAUTHENTICATED': 'Sesi Anda telah berakhir. Silakan login kembali.',
        'AUTH_REQUIRED': 'Sesi Anda telah berakhir. Silakan login kembali.',
        'TASK_NOT_FOUND': 'Tugas tidak ditemukan.',
        'NOT_ASSIGNED_DRIVER': 'Anda tidak ditugaskan untuk tugas ini.',
        'ADMIN_ONLY': 'Hanya admin yang dapat melakukan aksi ini.',
        'ITEM_NAME_REQUIRED': 'Nama barang wajib diisi.',
        'LICENSE_PLATE_REQUIRED': 'Nomor polisi kendaraan wajib diisi.',
        'DIMENSIONS_INCOMPLETE':
            'Panjang, lebar, dan tinggi barang harus diisi semua.',
        'DIMENSIONS_INVALID': 'Ukuran barang harus berupa angka lebih dari 0.',
        'ILLEGAL_TRANSITION': 'Transisi status tidak diizinkan.',
        'EVIDENCE_REQUIRED_PICKUP': 'Foto bukti pengambilan wajib diunggah.',
        'EVIDENCE_REQUIRED_DELIVERY': 'Foto bukti pengiriman wajib diunggah.',
        'EVIDENCE_OBJECT_MISSING':
            'Server tidak menemukan objek bukti di penyimpanan.',
        'EVIDENCE_PATH_INVALID': 'Lokasi objek bukti tidak valid.',
        'EVIDENCE_OWNER_MISMATCH': 'Bukti ini bukan milik sesi Anda.',
        'EVIDENCE_MIME_INVALID': 'Jenis berkas bukti tidak diizinkan.',
        'EVIDENCE_SIZE_INVALID': 'Ukuran berkas bukti tidak diizinkan.',
        'EVIDENCE_TYPE_INVALID': 'Jenis bukti tidak sesuai status tugas.',
        'TASK_ALREADY_COMPLETED': 'Tugas sudah selesai.',
        'TASK_NOT_EDITABLE':
            'Tugas tidak bisa diedit karena driver sudah menerimanya.',
        'CANNOT_REJECT_AFTER_ACCEPTING':
            'Tugas hanya dapat ditolak sebelum diterima.',
        'CANNOT_SUGGEST_SELF':
            'Tidak dapat menyarankan diri sendiri sebagai pengganti.',
        'REJECTION_REASON_REQUIRED': 'Alasan penolakan wajib diisi.',
        'DRIVER_NOT_FOUND': 'Driver tidak ditemukan.',
        'DRIVER_REQUIRED': 'Driver wajib dipilih.',
      };
      for (final entry in known.entries) {
        if (message.contains(entry.key)) return entry.value;
      }
      if (message.contains('Illegal transition')) {
        return 'Transisi status tidak diizinkan.';
      }
      return fallback;
    }
    return fallback;
  }

  /// Realtime/notification problems are logged, never surfaced as a mutation
  /// failure. `print` is intentional here: this app has no logging framework.
  static void _log(String scope, Object error) {
    // ignore: avoid_print
    print('TaskRepository.$scope error: $error');
  }
}
