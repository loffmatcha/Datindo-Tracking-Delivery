import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';

import 'package:dispatch_tracking/core/constants/enums.dart';
import 'package:dispatch_tracking/core/errors/result.dart';
import 'package:dispatch_tracking/features/tasks/data/task_repository.dart';
import 'package:dispatch_tracking/features/tasks/domain/task_model.dart';
import 'package:dispatch_tracking/features/tasks/presentation/task_provider.dart';

import 'mutation_pipeline_test.mocks.dart';

@GenerateMocks([TaskRepository])
void main() {
  late MockTaskRepository repository;
  late TaskProvider provider;

  setUp(() {
    repository = MockTaskRepository();
    provider = TaskProvider(taskRepository: repository);
    when(repository.getTaskStream(any)).thenAnswer((_) => const Stream.empty());
  });

  Task buildTask({
    String id = 't1',
    TaskStatus status = TaskStatus.PENDING,
    required DateTime updatedAt,
    String? assignedDriverId = 'd1',
    String? pickupEvidenceUrl,
    String? deliveryEvidenceUrl,
  }) {
    return Task(
      taskId: id,
      adminId: 'a1',
      assignedDriverId: assignedDriverId,
      taskType: 'Pengiriman Dokumen',
      vehicleRequired: 'Motor',
      itemSize: 'Kecil',
      pickupLocation: 'Kantor A',
      destinationLocation: 'Kantor B',
      status: status,
      createdAt: DateTime(2026, 1, 1, 8),
      updatedAt: updatedAt,
      pickupEvidenceUrl: pickupEvidenceUrl,
      deliveryEvidenceUrl: deliveryEvidenceUrl,
    );
  }

  final t0 = DateTime(2026, 1, 1, 8);
  final t1 = DateTime(2026, 1, 1, 9);
  final t2 = DateTime(2026, 1, 1, 10);

  group('Task creation', () {
    test(
      'forwards item details, plate and dimensions to the repository',
      () async {
        final committed = buildTask(updatedAt: t1);
        when(
          repository.createTask(
            taskType: anyNamed('taskType'),
            itemName: anyNamed('itemName'),
            vehicleRequired: anyNamed('vehicleRequired'),
            itemSize: anyNamed('itemSize'),
            pickupLocation: anyNamed('pickupLocation'),
            destinationLocation: anyNamed('destinationLocation'),
            licensePlate: anyNamed('licensePlate'),
            assignedDriverId: anyNamed('assignedDriverId'),
            itemLengthCm: anyNamed('itemLengthCm'),
            itemWidthCm: anyNamed('itemWidthCm'),
            itemHeightCm: anyNamed('itemHeightCm'),
          ),
        ).thenAnswer((_) async => Result.success(committed));

        final created = await provider.createTask(
          taskType: 'Pengiriman',
          itemName: 'Paket Dokumen',
          vehicleRequired: 'Motor',
          itemSize: 'Kecil',
          pickupLocation: 'Kantor A',
          destinationLocation: 'Kantor B',
          licensePlate: 'B 1234 XYZ',
          assignedDriverId: 'd1',
          itemLengthCm: 30,
          itemWidthCm: 20,
          itemHeightCm: 10,
        );

        expect(created?.taskId, 't1');
        expect(provider.actionError, isNull);
        verify(
          repository.createTask(
            taskType: 'Pengiriman',
            itemName: 'Paket Dokumen',
            vehicleRequired: 'Motor',
            itemSize: 'Kecil',
            pickupLocation: 'Kantor A',
            destinationLocation: 'Kantor B',
            licensePlate: 'B 1234 XYZ',
            assignedDriverId: 'd1',
            itemLengthCm: 30,
            itemWidthCm: 20,
            itemHeightCm: 10,
          ),
        ).called(1);
      },
    );

    test(
      'a server rejection surfaces its message and creates no local row',
      () async {
        when(
          repository.createTask(
            taskType: anyNamed('taskType'),
            itemName: anyNamed('itemName'),
            vehicleRequired: anyNamed('vehicleRequired'),
            itemSize: anyNamed('itemSize'),
            pickupLocation: anyNamed('pickupLocation'),
            destinationLocation: anyNamed('destinationLocation'),
            licensePlate: anyNamed('licensePlate'),
            assignedDriverId: anyNamed('assignedDriverId'),
            itemLengthCm: anyNamed('itemLengthCm'),
            itemWidthCm: anyNamed('itemWidthCm'),
            itemHeightCm: anyNamed('itemHeightCm'),
          ),
        ).thenAnswer(
          (_) async => Result.failure('Nomor polisi kendaraan wajib diisi.'),
        );

        final created = await provider.createTask(
          taskType: 'Pengiriman',
          itemName: 'Paket Dokumen',
          vehicleRequired: 'Motor',
          itemSize: 'Kecil',
          pickupLocation: 'Kantor A',
          destinationLocation: 'Kantor B',
          licensePlate: '',
        );

        expect(created, isNull);
        expect(provider.tasks, isEmpty);
        expect(provider.actionError, 'Nomor polisi kendaraan wajib diisi.');
      },
    );
  });

  group('Status transition', () {
    test(
      'valid transition -> PASS and the committed row is applied locally',
      () async {
        final committed = buildTask(
          status: TaskStatus.ON_THE_WAY,
          updatedAt: t1,
        );
        when(
          repository.updateTaskStatus(
            taskId: anyNamed('taskId'),
            newStatus: anyNamed('newStatus'),
            evidence: anyNamed('evidence'),
          ),
        ).thenAnswer((_) async => Result.success(committed));

        final success = await provider.updateTaskStatus(
          taskId: 't1',
          newStatus: TaskStatus.ON_THE_WAY,
        );

        expect(success, isTrue);
        expect(provider.actionError, isNull);
        verify(
          repository.updateTaskStatus(
            taskId: 't1',
            newStatus: TaskStatus.ON_THE_WAY,
            evidence: null,
          ),
        ).called(1);
      },
    );

    test('illegal transition -> FAIL with the server message', () async {
      when(
        repository.updateTaskStatus(
          taskId: anyNamed('taskId'),
          newStatus: anyNamed('newStatus'),
          evidence: anyNamed('evidence'),
        ),
      ).thenAnswer(
        (_) async => Result.failure('Transisi status tidak diizinkan.'),
      );

      final success = await provider.updateTaskStatus(
        taskId: 't1',
        newStatus: TaskStatus.COMPLETED,
      );

      expect(success, isFalse);
      expect(provider.actionError, 'Transisi status tidak diizinkan.');
    });
  });

  group('Photo evidence requirement', () {
    test('PICKED_UP without photo -> FAIL, nothing is committed', () async {
      when(
        repository.updateTaskStatus(
          taskId: anyNamed('taskId'),
          newStatus: anyNamed('newStatus'),
          evidence: anyNamed('evidence'),
        ),
      ).thenAnswer(
        (_) async => Result.failure('Foto bukti pengambilan wajib diunggah.'),
      );

      final success = await provider.updateTaskStatus(
        taskId: 't1',
        newStatus: TaskStatus.PICKED_UP,
      );

      expect(success, isFalse);
      expect(provider.actionError, contains('wajib diunggah'));
      // The rejected mutation must not have produced local state.
      expect(provider.selectedTask, isNull);
    });

    test(
      'PICKED_UP with photo -> PASS and the evidence path is committed',
      () async {
        final photo = XFile.fromData(
          Uint8List.fromList([1, 2, 3]),
          name: 'pickup.jpg',
        );
        final committed = buildTask(
          status: TaskStatus.PICKED_UP,
          updatedAt: t1,
          pickupEvidenceUrl: 't1/pickup.jpg',
        );

        when(
          repository.updateTaskStatus(
            taskId: anyNamed('taskId'),
            newStatus: anyNamed('newStatus'),
            evidence: anyNamed('evidence'),
          ),
        ).thenAnswer((_) async => Result.success(committed));

        final success = await provider.updateTaskStatus(
          taskId: 't1',
          newStatus: TaskStatus.PICKED_UP,
          evidence: photo,
        );

        expect(success, isTrue);
        final captured = verify(
          repository.updateTaskStatus(
            taskId: 't1',
            newStatus: TaskStatus.PICKED_UP,
            evidence: captureAnyNamed('evidence'),
          ),
        ).captured.single;
        expect(captured, isA<XFile>());
      },
    );

    test('COMPLETED without photo -> FAIL', () async {
      when(
        repository.updateTaskStatus(
          taskId: anyNamed('taskId'),
          newStatus: anyNamed('newStatus'),
          evidence: anyNamed('evidence'),
        ),
      ).thenAnswer(
        (_) async => Result.failure('Foto bukti pengiriman wajib diunggah.'),
      );

      final success = await provider.updateTaskStatus(
        taskId: 't1',
        newStatus: TaskStatus.COMPLETED,
      );

      expect(success, isFalse);
      expect(provider.actionError, contains('wajib diunggah'));
    });

    test('COMPLETED with photo -> PASS', () async {
      final photo = XFile.fromData(
        Uint8List.fromList([4, 5, 6]),
        name: 'delivery.jpg',
      );
      final committed = buildTask(
        status: TaskStatus.COMPLETED,
        updatedAt: t1,
        deliveryEvidenceUrl: 't1/delivery.jpg',
      );

      when(
        repository.updateTaskStatus(
          taskId: anyNamed('taskId'),
          newStatus: anyNamed('newStatus'),
          evidence: anyNamed('evidence'),
        ),
      ).thenAnswer((_) async => Result.success(committed));

      final success = await provider.updateTaskStatus(
        taskId: 't1',
        newStatus: TaskStatus.COMPLETED,
        evidence: photo,
      );

      expect(success, isTrue);
      expect(provider.actionError, isNull);
    });

    test('a failed evidence upload aborts the transition', () async {
      when(
        repository.updateTaskStatus(
          taskId: anyNamed('taskId'),
          newStatus: anyNamed('newStatus'),
          evidence: anyNamed('evidence'),
        ),
      ).thenAnswer((_) async => Result.failure('Gagal mengunggah foto bukti.'));

      final success = await provider.updateTaskStatus(
        taskId: 't1',
        newStatus: TaskStatus.PICKED_UP,
        evidence: XFile.fromData(Uint8List.fromList([1]), name: 'pickup.jpg'),
      );

      expect(success, isFalse);
      expect(provider.actionError, contains('Gagal mengunggah'));
    });
  });

  group('Mutation success is independent of side effects', () {
    test(
      'database commit + notification failure -> operation stays SUCCESS',
      () async {
        // Notifications are dispatched by a database webhook (pg_net) AFTER the
        // transaction commits. There is no notification call on this code path
        // at all, so a dead FCM endpoint cannot influence the result.
        final committed = buildTask(status: TaskStatus.ACCEPTED, updatedAt: t1);
        when(repository.acceptTask(taskId: anyNamed('taskId')))
            .thenAnswer((_) async => Result.success(committed));

        final success = await provider.acceptTask(taskId: 't1');

        expect(success, isTrue);
        expect(provider.actionError, isNull);
      },
    );

    test('realtime stream error does not flip a succeeded mutation', () async {
      final controller = StreamController<Task?>();
      when(repository.getTaskStream(any)).thenAnswer((_) => controller.stream);
      when(repository.getTask(any))
          .thenAnswer((_) async => Result.success(buildTask(updatedAt: t0)));

      await provider.listenToTask('t1');

      final committed = buildTask(status: TaskStatus.ACCEPTED, updatedAt: t1);
      when(repository.acceptTask(taskId: anyNamed('taskId')))
          .thenAnswer((_) async => Result.success(committed));

      final success = await provider.acceptTask(taskId: 't1');
      expect(success, isTrue);

      // Realtime breaks *after* the mutation committed.
      controller.addError(Exception('realtime socket closed'));
      await Future<void>.delayed(Duration.zero);

      expect(provider.selectedTask?.status, TaskStatus.ACCEPTED);

      await controller.close();
    });

    test('a stale realtime echo cannot overwrite a newer committed row', () async {
      final controller = StreamController<Task?>();
      when(repository.getTaskStream(any)).thenAnswer((_) => controller.stream);
      when(repository.getTask(any))
          .thenAnswer((_) async => Result.success(buildTask(updatedAt: t0)));

      await provider.listenToTask('t1');

      final committed = buildTask(status: TaskStatus.ACCEPTED, updatedAt: t2);
      when(repository.acceptTask(taskId: anyNamed('taskId')))
          .thenAnswer((_) async => Result.success(committed));
      await provider.acceptTask(taskId: 't1');
      expect(provider.selectedTask?.status, TaskStatus.ACCEPTED);

      // Realtime replays the pre-mutation row (a real Supabase behaviour right
      // after a write). It must be ignored — this is what made the UI appear
      // to lag and then show a stale status.
      controller.add(buildTask(status: TaskStatus.PENDING, updatedAt: t0));
      await Future<void>.delayed(Duration.zero);

      expect(provider.selectedTask?.status, TaskStatus.ACCEPTED);

      await controller.close();
    });

    test('a newer realtime row IS applied', () async {
      final controller = StreamController<Task?>();
      when(repository.getTaskStream(any)).thenAnswer((_) => controller.stream);
      when(repository.getTask(any))
          .thenAnswer((_) async => Result.success(buildTask(updatedAt: t0)));

      await provider.listenToTask('t1');

      controller.add(buildTask(status: TaskStatus.ON_THE_WAY, updatedAt: t2));
      await Future<void>.delayed(Duration.zero);

      expect(provider.selectedTask?.status, TaskStatus.ON_THE_WAY);

      await controller.close();
    });
  });
}
