import 'dart:typed_data';

import 'package:dispatch_tracking/core/constants/enums.dart';
import 'package:dispatch_tracking/core/errors/result.dart';
import 'package:dispatch_tracking/features/tasks/domain/task_model.dart';

/// Metadata about one object in the private evidence bucket.
///
/// `ownerId` is best-effort: Supabase's list endpoint may not return it. It is
/// never treated as the authorization authority — the RPC re-validates
/// ownership server-side against `storage.objects`.
class StorageObjectInfo {
  final String name;
  final int? sizeBytes;
  final String? mimeType;
  final String? ownerId;
  final DateTime? updatedAt;

  const StorageObjectInfo({
    required this.name,
    this.sizeBytes,
    this.mimeType,
    this.ownerId,
    this.updatedAt,
  });

  String get fileName {
    final parts = name.split('/');
    return parts.isEmpty ? name : parts.last;
  }
}

/// Stable error markers shared by the remote store and the queue controller.
abstract final class EvidenceResultCodes {
  static const String alreadyExists = 'EVIDENCE_OBJECT_ALREADY_EXISTS';
  static const String unauthorized = 'EVIDENCE_UNAUTHORIZED';
}

/// The remote operations the evidence queue needs.
///
/// Abstracted so synchronization, retries, and conflict handling can be unit
/// tested without a network client. The production implementation is
/// `TaskRepository`.
abstract class EvidenceRemoteStore {
  Future<Result<Task>> getTask(String taskId);

  Future<Result<List<StorageObjectInfo>>> listEvidenceObjects(String taskId);

  Future<Result<void>> uploadEvidenceBytes({
    required String objectPath,
    required Uint8List bytes,
    required String contentType,
    required bool upsert,
  });

  Future<Result<Task>> commitEvidenceTransition({
    required String taskId,
    required TaskStatus newStatus,
    required EvidenceType evidenceType,
    required String evidencePath,
  });
}
