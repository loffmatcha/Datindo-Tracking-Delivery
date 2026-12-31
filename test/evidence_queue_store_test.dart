import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:dispatch_tracking/core/constants/enums.dart';
import 'package:dispatch_tracking/features/evidence/data/evidence_queue_store.dart';
import 'package:dispatch_tracking/features/evidence/domain/evidence_models.dart';

QueuedEvidence _item(
  String id, {
  String taskId = 'task-1',
  String driverId = 'driver-1',
  EvidenceQueueStatus status = EvidenceQueueStatus.pendingUpload,
}) {
  final time = DateTime(2026, 1, 1, 10);
  return QueuedEvidence(
    id: id,
    taskId: taskId,
    driverId: driverId,
    driverName: 'Driver',
    evidenceType: EvidenceType.PICKUP,
    source: EvidenceSource.camera,
    localPath: '/tmp/$id.jpg',
    originalPath: '/tmp/$id.orig.jpg',
    mimeType: 'image/jpeg',
    sizeBytes: 1000,
    sha256: 'a' * 64,
    objectPath: '$taskId/pickup.jpg',
    width: 100,
    height: 100,
    metadata: CaptureMetadata.camera(
      capturedAt: time,
      uploadTime: time,
      captureGps: const GpsFix(latitude: -6.2, longitude: 106.8),
    ),
    status: status,
    attempts: 0,
    createdAt: time,
    updatedAt: time,
    expectedStatus: TaskStatus.ON_THE_WAY,
    targetStatus: TaskStatus.PICKED_UP,
  );
}

void main() {
  late Directory temp;
  late EvidenceQueueStore store;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('evidence_queue_test_');
    store = EvidenceQueueStore(rootDirectory: temp);
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('items survive process recreation', () async {
    await store.saveAll([_item('id-1'), _item('id-2', driverId: 'driver-2')]);

    // A new store instance simulates a fresh process opening the same folder.
    final reopened = EvidenceQueueStore(rootDirectory: temp);
    final items = await reopened.load();

    expect(items, hasLength(2));
    expect(items.first.id, 'id-1');
    expect(items.first.objectPath, 'task-1/pickup.jpg');
    expect(items.first.metadata.captureGps!.latitude, -6.2);
    expect(items.last.driverId, 'driver-2');
  });

  test('concurrent manifest mutations are serialized', () async {
    await Future.wait(
      List.generate(20, (index) => store.upsert(_item('id-$index'))),
    );

    final items = await EvidenceQueueStore(rootDirectory: temp).load();
    expect(items, hasLength(20));
    expect(items.map((item) => item.id).toSet().length, 20);
  });

  test('a malformed manifest is quarantined, not fatal', () async {
    final dir = Directory(
      '${temp.path}${Platform.pathSeparator}evidence_queue',
    );
    await dir.create(recursive: true);
    final manifest = File('${dir.path}${Platform.pathSeparator}manifest.json');
    await manifest.writeAsString('{ this is not json');

    final items = await store.load();
    expect(items, isEmpty);

    final files = dir.listSync().map((entity) => entity.path).toList();
    expect(
      files.any((path) => path.contains('.corrupt.')),
      isTrue,
      reason: 'the bad manifest should be preserved for diagnosis',
    );
    expect(await manifest.exists(), isFalse);
  });

  test('an interrupted write is recovered from the temp file', () async {
    final dir = Directory(
      '${temp.path}${Platform.pathSeparator}evidence_queue',
    );
    await dir.create(recursive: true);
    final payload = jsonEncode({
      'version': 1,
      'items': [_item('recovered').toJson()],
    });
    final tmp = File('${dir.path}${Platform.pathSeparator}manifest.123.tmp');
    await tmp.writeAsString(payload);

    final items = await store.load();

    expect(items, hasLength(1));
    expect(items.single.id, 'recovered');
    expect(
      File('${dir.path}${Platform.pathSeparator}manifest.json').existsSync(),
      isTrue,
    );
  });

  test('processed files are written, read and deleted safely', () async {
    final bytes = Uint8List.fromList(List.generate(32, (i) => i));
    final path = await store.writeProcessedFile('id-1', bytes);

    expect(await store.readFile(path), equals(bytes));

    await store.deletePaths([path]);
    expect(await store.readFile(path), isNull);
  });

  test('unsafe file names are rejected', () async {
    expect(
      () => store.writeProcessedFile('../evil', Uint8List.fromList([1])),
      throwsArgumentError,
    );
  });

  test('removing an item preserves the others', () async {
    await store.saveAll([_item('id-1'), _item('id-2')]);
    await store.remove('id-1');

    final items = await store.load();
    expect(items.map((item) => item.id), ['id-2']);
  });
}
