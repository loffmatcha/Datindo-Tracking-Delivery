import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dispatch_tracking/core/constants/enums.dart';
import 'package:dispatch_tracking/core/errors/result.dart';
import 'package:dispatch_tracking/features/auth/domain/user_model.dart';
import 'package:dispatch_tracking/features/evidence/data/evidence_image_processor.dart';
import 'package:dispatch_tracking/features/evidence/data/evidence_location_provider.dart';
import 'package:dispatch_tracking/features/evidence/data/evidence_queue_store.dart';
import 'package:dispatch_tracking/features/evidence/data/evidence_remote_store.dart';
import 'package:dispatch_tracking/features/evidence/domain/evidence_models.dart';
import 'package:dispatch_tracking/features/evidence/presentation/evidence_queue_controller.dart';
import 'package:dispatch_tracking/features/tasks/domain/task_model.dart';

Task _task({
  TaskStatus status = TaskStatus.ON_THE_WAY,
  String driverId = 'driver-1',
  String? pickupPath,
  String? deliveryPath,
}) {
  return Task(
    taskId: 'task-1',
    adminId: 'admin-1',
    assignedDriverId: driverId,
    taskType: 'Pengiriman',
    itemName: 'Barang',
    vehicleRequired: 'Motor',
    itemSize: 'Kecil',
    pickupLocation: 'A',
    destinationLocation: 'B',
    status: status,
    createdAt: DateTime(2026, 1, 1),
    updatedAt: DateTime(2026, 1, 1),
    pickupEvidenceUrl: pickupPath,
    deliveryEvidenceUrl: deliveryPath,
  );
}

AppUser _user(String id, {UserRole role = UserRole.DRIVER}) {
  return AppUser(
    id: id,
    name: 'User $id',
    email: '$id@example.test',
    phone: '',
    role: role,
    createdAt: DateTime(2026, 1, 1),
    updatedAt: DateTime(2026, 1, 1),
  );
}

class _FakeProcessor extends EvidenceImageProcessor {
  @override
  Future<ProcessedEvidence> process({
    required Uint8List sourceBytes,
    required EvidenceSource source,
    required CaptureMetadata metadata,
    required String taskId,
    required EvidenceType evidenceType,
    required String driverId,
    required String driverName,
  }) async {
    final bytes = Uint8List.fromList(List.filled(1024, 7));
    return ProcessedEvidence(
      bytes: bytes,
      mimeType: 'image/jpeg',
      sha256: sha256.convert(bytes).toString(),
      width: 100,
      height: 100,
      metadata: metadata,
    );
  }
}

class _FakeLocation implements EvidenceLocationProvider {
  _FakeLocation(this.fix);

  GpsFix? fix;

  @override
  Future<GpsFix?> currentFix() async => fix;
}

class _FakeRemote implements EvidenceRemoteStore {
  _FakeRemote(this.task);

  Task task;
  final Map<String, StorageObjectInfo> objects = {};
  bool failGetTask = false;
  bool failList = false;
  bool failUpload = false;
  bool failCommit = false;
  String? uploadErrorCode;
  String? commitError;

  int getTaskCalls = 0;
  int listCalls = 0;
  int uploadCalls = 0;
  int commitCalls = 0;

  @override
  Future<Result<Task>> getTask(String taskId) async {
    getTaskCalls++;
    if (failGetTask) return Result.failure('offline');
    return Result.success(task);
  }

  @override
  Future<Result<List<StorageObjectInfo>>> listEvidenceObjects(
    String taskId,
  ) async {
    listCalls++;
    if (failList) return Result.failure('offline');
    return Result.success(objects.values.toList());
  }

  @override
  Future<Result<void>> uploadEvidenceBytes({
    required String objectPath,
    required Uint8List bytes,
    required String contentType,
    required bool upsert,
  }) async {
    uploadCalls++;
    if (failUpload) {
      return Result.failure(uploadErrorCode ?? 'offline');
    }
    final fileName = objectPath.split('/').last;
    final alreadyThere = objects.keys.any(
      (key) => key == objectPath || key.endsWith('/$fileName'),
    );
    if (alreadyThere && !upsert) {
      return Result.failure(EvidenceResultCodes.alreadyExists);
    }
    objects[objectPath] = StorageObjectInfo(
      name: objectPath,
      sizeBytes: bytes.length,
      mimeType: contentType,
    );
    return Result.success(null);
  }

  @override
  Future<Result<Task>> commitEvidenceTransition({
    required String taskId,
    required TaskStatus newStatus,
    required EvidenceType evidenceType,
    required String evidencePath,
  }) async {
    commitCalls++;
    if (failCommit) {
      return Result.failure(commitError ?? 'offline');
    }

    final expected = switch (newStatus) {
      TaskStatus.PICKED_UP => TaskStatus.ON_THE_WAY,
      TaskStatus.COMPLETED => TaskStatus.PICKED_UP,
      _ => null,
    };
    if (expected == null || task.status != expected) {
      return Result.failure('ILLEGAL_TRANSITION');
    }

    task = task.copyWith(
      status: newStatus,
      pickupEvidenceUrl: evidenceType == EvidenceType.PICKUP
          ? evidencePath
          : task.pickupEvidenceUrl,
      deliveryEvidenceUrl: evidenceType == EvidenceType.DELIVERY
          ? evidencePath
          : task.deliveryEvidenceUrl,
    );
    return Result.success(task);
  }
}

class _CleanupFailingStore extends EvidenceQueueStore {
  _CleanupFailingStore({super.rootDirectory});

  @override
  Future<void> deletePaths(Iterable<String?> paths) async {
    throw StateError('cleanup failed');
  }
}

void main() {
  late Directory temp;
  late _FakeRemote remote;
  late _FakeProcessor processor;
  late _FakeLocation location;
  late EvidenceQueueController controller;
  late DateTime now;
  var idCounter = 0;

  EvidenceQueueController buildController({
    EvidenceQueueStore? store,
    EvidenceImageProcessor? imageProcessor,
  }) {
    return EvidenceQueueController(
      remote: remote,
      store: store ?? EvidenceQueueStore(rootDirectory: temp),
      processor: imageProcessor ?? processor,
      locationProvider: location,
      clock: () => now,
      idGenerator: () => 'id-${idCounter++}',
    );
  }

  Future<QueuedEvidence> enqueueOn(
    EvidenceQueueController target, {
    EvidenceSource source = EvidenceSource.camera,
    CaptureMetadata? cameraMetadata,
  }) {
    return target.enqueue(
      taskId: 'task-1',
      evidenceType: EvidenceType.PICKUP,
      expectedStatus: TaskStatus.ON_THE_WAY,
      targetStatus: TaskStatus.PICKED_UP,
      sourceBytes: Uint8List.fromList([1, 2, 3]),
      sourceExtension: 'jpg',
      source: source,
      driverId: 'driver-1',
      driverName: 'Budi',
      capturedAt: source == EvidenceSource.camera ? now : null,
      captureGps: source == EvidenceSource.camera
          ? const GpsFix(latitude: -6.2, longitude: 106.8, accuracyMeters: 5)
          : null,
      cameraMetadata: cameraMetadata,
    );
  }

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('evidence_controller_test_');
    now = DateTime(2026, 1, 1, 10);
    idCounter = 0;
    remote = _FakeRemote(_task());
    processor = _FakeProcessor();
    location = _FakeLocation(
      const GpsFix(latitude: -6.3, longitude: 106.9, accuracyMeters: 9),
    );
    controller = buildController();
    await controller.reconcileForUser(_user('driver-1'));
  });

  tearDown(() async {
    controller.dispose();
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('online capture uploads, verifies and commits exactly once', () async {
    final committed = <Task>[];
    final subscription = controller.committedTasks.listen(committed.add);
    addTearDown(subscription.cancel);

    final item = await enqueueOn(controller);
    await pumpEventQueue();

    expect(item.status, EvidenceQueueStatus.completed);
    expect(remote.uploadCalls, 1);
    expect(remote.commitCalls, 1);
    expect(remote.task.status, TaskStatus.PICKED_UP);
    expect(remote.task.pickupEvidenceUrl, 'task-1/pickup.jpg');
    expect(remote.objects.keys, contains('task-1/pickup.jpg'));
    expect(committed.single.status, TaskStatus.PICKED_UP);

    final persisted = await EvidenceQueueStore(rootDirectory: temp).load();
    expect(persisted.single.status, EvidenceQueueStatus.completed);
  });

  test(
    'offline capture never changes task status and survives restart',
    () async {
      remote.failGetTask = true;

      final item = await enqueueOn(controller);

      expect(item.status, EvidenceQueueStatus.retryableError);
      expect(remote.commitCalls, 0);
      expect(remote.task.status, TaskStatus.ON_THE_WAY);

      // Simulate a new process opening the same app-private storage.
      final restarted = buildController();
      addTearDown(restarted.dispose);
      await restarted.reconcileForUser(_user('driver-1'));
      final restored = restarted.itemsForTask('task-1');
      expect(restored, hasLength(1));
      expect(restored.single.status, EvidenceQueueStatus.retryableError);

      remote.failGetTask = false;
      await restarted.retry(restored.single.id);

      expect(
        restarted.itemsForTask('task-1').single.status,
        EvidenceQueueStatus.completed,
      );
      expect(remote.task.status, TaskStatus.PICKED_UP);
      expect(remote.commitCalls, 1);
    },
  );

  test('queue items are bound to their originating driver', () async {
    remote.failGetTask = true;
    final item = await enqueueOn(controller);
    expect(item.status, EvidenceQueueStatus.retryableError);

    // Another driver signs in. The pending item must not be uploaded for them.
    remote.failGetTask = false;
    await controller.reconcileForUser(_user('driver-2'));
    await controller.syncNow();

    expect(remote.uploadCalls, 0);
    expect(remote.commitCalls, 0);
    expect(controller.itemsForTask('task-1'), isEmpty);

    // The original driver signs back in and the queue resumes.
    await controller.reconcileForUser(_user('driver-1'));
    await controller.retry(item.id);

    expect(remote.task.assignedDriverId, 'driver-1');
    expect(remote.task.status, TaskStatus.PICKED_UP);
    expect(
      controller.itemsForTask('task-1').single.status,
      EvidenceQueueStatus.completed,
    );
  });

  test('an Admin session never synchronizes driver evidence', () async {
    remote.failGetTask = true;
    await enqueueOn(controller);

    await controller.reconcileForUser(_user('admin-1', role: UserRole.ADMIN));
    await controller.syncNow();

    expect(remote.uploadCalls, 0);
    expect(remote.commitCalls, 0);
  });

  test(
    'duplicate captures for the same task/type are not queued twice',
    () async {
      remote.failGetTask = true;
      final first = await enqueueOn(controller);
      final second = await enqueueOn(controller);

      expect(second.id, first.id);
      expect(controller.itemsForTask('task-1'), hasLength(1));
    },
  );

  test(
    'upload success followed by RPC failure retries only the commit',
    () async {
      remote.failCommit = true;

      final item = await enqueueOn(controller);
      expect(item.status, EvidenceQueueStatus.pendingCommit);
      expect(remote.uploadCalls, 1);
      expect(remote.commitCalls, 1);

      remote.failCommit = false;
      await controller.retry(item.id);

      expect(remote.uploadCalls, 1, reason: 'the verified object is reused');
      expect(remote.commitCalls, 2);
      expect(remote.task.status, TaskStatus.PICKED_UP);
      expect(
        controller.itemsForTask('task-1').single.status,
        EvidenceQueueStatus.completed,
      );
    },
  );

  test('RPC success with local cleanup failure is not replayed', () async {
    final failingStore = _CleanupFailingStore(rootDirectory: temp);
    final isolated = buildController(store: failingStore);
    addTearDown(isolated.dispose);
    await isolated.reconcileForUser(_user('driver-1'));

    final item = await enqueueOn(isolated);

    expect(item.status, EvidenceQueueStatus.completed);
    expect(remote.commitCalls, 1);

    await isolated.retry(item.id);
    expect(remote.commitCalls, 1, reason: 'a completed item is never replayed');
  });

  test('a reassigned task becomes a conflict without uploading', () async {
    remote.failGetTask = true;
    final item = await enqueueOn(controller);
    expect(item.status, EvidenceQueueStatus.retryableError);

    remote.failGetTask = false;
    remote.task = _task(driverId: 'driver-2');
    await controller.retry(item.id);

    final updated = controller.itemsForTask('task-1').single;
    expect(updated.status, EvidenceQueueStatus.conflict);
    expect(updated.lastError, contains('dialihkan'));
    expect(remote.uploadCalls, 0);
    expect(remote.commitCalls, 0);
  });

  test(
    'an existing object with a different size is never overwritten',
    () async {
      remote.objects['task-1/pickup.jpg'] = const StorageObjectInfo(
        name: 'task-1/pickup.jpg',
        sizeBytes: 999999,
        mimeType: 'image/jpeg',
      );

      final item = await enqueueOn(controller);

      expect(item.status, EvidenceQueueStatus.conflict);
      expect(item.lastError, contains('tidak ditimpa'));
      expect(remote.uploadCalls, 0);
      expect(remote.commitCalls, 0);
    },
  );

  test('EVIDENCE_OBJECT_MISSING is retried, then becomes permanent', () async {
    remote.failCommit = true;
    remote.commitError = 'EVIDENCE_OBJECT_MISSING';

    final item = await enqueueOn(controller);
    expect(item.status, EvidenceQueueStatus.pendingCommit);
    expect(item.attempts, 1);

    now = now.add(const Duration(hours: 1));
    await controller.syncNow();
    expect(
      controller.itemsForTask('task-1').single.status,
      EvidenceQueueStatus.pendingCommit,
    );

    now = now.add(const Duration(hours: 1));
    await controller.syncNow();
    final finalItem = controller.itemsForTask('task-1').single;
    expect(finalItem.status, EvidenceQueueStatus.permanentError);
    expect(remote.uploadCalls, 1, reason: 'the object is not re-uploaded');
  });

  test(
    'a task already at the target status reconciles without mutation',
    () async {
      remote.task = _task(
        status: TaskStatus.PICKED_UP,
        pickupPath: 'task-1/pickup.jpg',
      );
      remote.objects['task-1/pickup.jpg'] = const StorageObjectInfo(
        name: 'task-1/pickup.jpg',
        sizeBytes: 1024,
        mimeType: 'image/jpeg',
      );

      final item = await enqueueOn(controller);

      expect(item.status, EvidenceQueueStatus.completed);
      expect(remote.uploadCalls, 0);
      expect(remote.commitCalls, 0);
    },
  );

  test(
    'gallery uploads label the device location as upload-time only',
    () async {
      final item = await enqueueOn(controller, source: EvidenceSource.gallery);

      expect(item.metadata.captureGps, isNull);
      expect(item.metadata.uploadGps, isNotNull);
      expect(item.metadata.uploadGps!.isUploadTime, isTrue);
      expect(item.metadata.uploadGps!.latitude, -6.3);
    },
  );

  test('an in-app camera snapshot is stored verbatim', () async {
    final snapshot = CaptureMetadata.camera(
      capturedAt: DateTime(2026, 1, 1, 9),
      uploadTime: DateTime(2026, 1, 1, 9),
      captureGps: const GpsFix(
        latitude: -6.25,
        longitude: 106.85,
        accuracyMeters: 4,
      ),
      captureAddress: 'Jl. Snapshot No. 5, Jakarta',
    );

    final item = await enqueueOn(controller, cameraMetadata: snapshot);

    expect(item.metadata.capturedAt, DateTime(2026, 1, 1, 9));
    expect(item.metadata.captureAddress, 'Jl. Snapshot No. 5, Jakarta');
    expect(item.metadata.captureGps!.latitude, -6.25);
    expect(item.createdAt, DateTime(2026, 1, 1, 9));
    expect(item.status, EvidenceQueueStatus.completed);
  });
}
