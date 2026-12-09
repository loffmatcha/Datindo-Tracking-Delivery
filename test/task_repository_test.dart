import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:dispatch_tracking/core/constants/enums.dart';
import 'package:dispatch_tracking/features/tasks/data/task_repository.dart';

/// Tests for the parts of [TaskRepository] that are pure or that fail before
/// any network call.
///
/// The evidence gate is the important one: the repository must refuse a
/// PICKED_UP / COMPLETED transition with no photo *before* it talks to
/// Supabase, so a driver cannot advance the status by bypassing the UI.
void main() {
  // Never used: every assertion below either inspects a static helper or hits
  // the client-side gate that returns before any HTTP request is made.
  final repository = TaskRepository(
    supabase: SupabaseClient('http://127.0.0.1:1', 'test-key'),
  );

  group('Evidence requirement mapping', () {
    test('PICKED_UP requires PICKUP evidence', () {
      expect(
        EvidenceType.requiredForStatus(TaskStatus.PICKED_UP),
        EvidenceType.PICKUP,
      );
    });

    test('COMPLETED requires DELIVERY evidence', () {
      expect(
        EvidenceType.requiredForStatus(TaskStatus.COMPLETED),
        EvidenceType.DELIVERY,
      );
    });

    test('ACCEPTED and ON_THE_WAY require no evidence', () {
      expect(EvidenceType.requiredForStatus(TaskStatus.ACCEPTED), isNull);
      expect(EvidenceType.requiredForStatus(TaskStatus.ON_THE_WAY), isNull);
    });

    test('ACCEPTED is reachable from PENDING and is not an evidence step', () {
      expect(TaskStatus.PENDING.canTransitionTo(TaskStatus.ACCEPTED), isTrue);
      expect(EvidenceType.requiredForStatus(TaskStatus.ACCEPTED), isNull);
    });
  });

  group('Storage object path convention', () {
    test('is {task_id}/{evidence_type}.{ext}, lower-cased', () {
      expect(
        TaskRepository.buildEvidencePath(
          'abc-123',
          EvidenceType.PICKUP,
          '/tmp/PHOTO.JPG',
        ),
        'abc-123/pickup.jpg',
      );
      expect(
        TaskRepository.buildEvidencePath(
          'abc-123',
          EvidenceType.DELIVERY,
          'file.png',
        ),
        'abc-123/delivery.png',
      );
    });

    test('falls back to jpg for an unusable extension', () {
      expect(
        TaskRepository.buildEvidencePath('t', EvidenceType.PICKUP, 'noext'),
        't/pickup.jpg',
      );
      expect(
        TaskRepository.buildEvidencePath('t', EvidenceType.PICKUP, '/a/b/.hidden'),
        't/pickup.jpg',
      );
    });

    test('a crafted filename cannot inject path separators', () {
      expect(
        TaskRepository.buildEvidencePath(
          't',
          EvidenceType.PICKUP,
          '/tmp/evil.xyz/../../other',
        ),
        't/pickup.jpg',
      );
    });
  });

  group('Client-side evidence gate', () {
    test('PICKED_UP without photo -> FAIL before any network call', () async {
      final result = await repository.updateTaskStatus(
        taskId: 't1',
        newStatus: TaskStatus.PICKED_UP,
      );

      expect(result.isFailure, isTrue);
      expect(result.error, contains('wajib diunggah'));
    });

    test('COMPLETED without photo -> FAIL before any network call', () async {
      final result = await repository.updateTaskStatus(
        taskId: 't1',
        newStatus: TaskStatus.COMPLETED,
      );

      expect(result.isFailure, isTrue);
      expect(result.error, contains('wajib diunggah'));
    });

    test('the failure names the status it refused to reach', () async {
      final pickup = await repository.updateTaskStatus(
        taskId: 't1',
        newStatus: TaskStatus.PICKED_UP,
      );
      final completed = await repository.updateTaskStatus(
        taskId: 't1',
        newStatus: TaskStatus.COMPLETED,
      );

      expect(pickup.error, contains(TaskStatus.PICKED_UP.displayName));
      expect(completed.error, contains(TaskStatus.COMPLETED.displayName));
    });

    test('an unreachable backend is reported as a transport failure, not as a '
        'missing photo', () async {
      // With a photo attached the gate passes and the call reaches the
      // (unreachable) backend. That must surface as a connection error — it
      // must never be confused with the evidence-required rejection.
      final result = await repository.updateTaskStatus(
        taskId: 't1',
        newStatus: TaskStatus.PICKED_UP,
        evidence: XFile.fromData(Uint8List.fromList([1, 2, 3]), name: 'pickup.jpg'),
      );

      expect(result.isFailure, isTrue);
      expect(result.error, isNot(contains('wajib diunggah')));
    });
  });
}
