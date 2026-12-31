import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import 'package:dispatch_tracking/features/evidence/domain/evidence_models.dart';

/// Durable, app-private storage for the evidence queue.
///
/// The manifest is one JSON document written to a temp file and renamed into
/// place. Mutations are serialized through a single future chain so two
/// concurrent captures cannot interleave read-modify-write cycles. A malformed
/// manifest is quarantined instead of crashing the queue.
class EvidenceQueueStore {
  final Directory? rootDirectoryOverride;

  Directory? _root;
  Future<void> _chain = Future<void>.value();

  EvidenceQueueStore({Directory? rootDirectory})
    : rootDirectoryOverride = rootDirectory;

  Future<Directory> _rootDir() async {
    final existing = _root;
    if (existing != null) return existing;
    final base =
        rootDirectoryOverride ?? await getApplicationSupportDirectory();
    final dir = Directory(
      '${base.path}${Platform.pathSeparator}evidence_queue',
    );
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _root = dir;
    return dir;
  }

  Future<T> _serialized<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _chain = _chain.then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stack) {
        completer.completeError(error, stack);
      }
    });
    return completer.future;
  }

  Future<File> _manifest() async {
    final root = await _rootDir();
    return File('${root.path}${Platform.pathSeparator}manifest.json');
  }

  Future<Directory> _filesDir() async {
    final root = await _rootDir();
    final dir = Directory('${root.path}${Platform.pathSeparator}files');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// Loads every persisted item. Corrupt data is quarantined and returns an
  /// empty queue rather than throwing.
  Future<List<QueuedEvidence>> load() => _serialized(_loadUnlocked);

  Future<List<QueuedEvidence>> _loadUnlocked() async {
    final manifest = await _manifest();
    if (!await manifest.exists()) {
      final recovered = await _recoverFromTemp(manifest);
      if (recovered != null) return recovered;
      return <QueuedEvidence>[];
    }

    try {
      return _decode(await manifest.readAsString());
    } catch (_) {
      await _quarantine(manifest);
      return <QueuedEvidence>[];
    }
  }

  Future<List<QueuedEvidence>?> _recoverFromTemp(File manifest) async {
    final root = await _rootDir();
    final candidates = await root
        .list()
        .where((entity) => entity is File && entity.path.endsWith('.tmp'))
        .cast<File>()
        .toList();
    if (candidates.isEmpty) return null;
    candidates.sort((a, b) {
      final aTime = a.statSync().modified;
      final bTime = b.statSync().modified;
      return bTime.compareTo(aTime);
    });
    for (final candidate in candidates) {
      try {
        final items = _decode(await candidate.readAsString());
        await _writeManifest(manifest, items);
        return items;
      } catch (_) {
        // Try the next temp file.
      }
    }
    return null;
  }

  List<QueuedEvidence> _decode(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map || decoded['items'] is! List) {
      throw const FormatException('Malformed evidence manifest');
    }
    final items = <QueuedEvidence>[];
    for (final entry in decoded['items'] as List) {
      final item = QueuedEvidence.fromJson(entry);
      if (item != null) items.add(item);
    }
    return items;
  }

  Future<void> _quarantine(File manifest) async {
    try {
      final stamp = DateTime.now().microsecondsSinceEpoch;
      await manifest.rename('${manifest.path}.corrupt.$stamp.json');
    } catch (_) {
      try {
        await manifest.delete();
      } catch (_) {}
    }
  }

  Future<void> saveAll(List<QueuedEvidence> items) {
    return _serialized(() async {
      await _writeManifest(await _manifest(), items);
    });
  }

  /// Replaces one item by id, serialized with every other manifest mutation.
  Future<void> upsert(QueuedEvidence item) {
    return _serialized(() async {
      final items = await _loadUnlocked();
      final next = <QueuedEvidence>[];
      var replaced = false;
      for (final existing in items) {
        if (existing.id == item.id) {
          next.add(item);
          replaced = true;
        } else {
          next.add(existing);
        }
      }
      if (!replaced) next.add(item);
      await _writeManifest(await _manifest(), next);
    });
  }

  Future<void> remove(String id) {
    return _serialized(() async {
      final items = await _loadUnlocked();
      final next = items.where((item) => item.id != id).toList();
      await _writeManifest(await _manifest(), next);
    });
  }

  Future<void> _writeManifest(File manifest, List<QueuedEvidence> items) async {
    final payload = jsonEncode({
      'version': 1,
      'items': items.map((item) => item.toJson()).toList(),
    });
    final tmp = File(
      '${manifest.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    await tmp.writeAsString(payload, flush: true);
    if (await manifest.exists()) {
      await manifest.delete();
    }
    await tmp.rename(manifest.path);
  }

  Future<File> _evidenceFile(String fileName) async {
    _validateFileName(fileName);
    final dir = await _filesDir();
    return File('${dir.path}${Platform.pathSeparator}$fileName');
  }

  /// Writes the processed JPEG and returns its absolute path.
  Future<String> writeProcessedFile(String id, Uint8List bytes) {
    return _writeFile('$id.jpg', bytes);
  }

  /// Writes the original source bytes (retained until synchronization).
  Future<String> writeOriginalFile(
    String id,
    String extension,
    Uint8List bytes,
  ) {
    final safeExt = RegExp(r'^[a-zA-Z0-9]{1,5}$').hasMatch(extension)
        ? extension.toLowerCase()
        : 'bin';
    return _writeFile('$id.orig.$safeExt', bytes);
  }

  Future<String> _writeFile(String fileName, Uint8List bytes) async {
    final file = await _evidenceFile(fileName);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    if (await file.exists()) await file.delete();
    await tmp.rename(file.path);
    return file.path;
  }

  Future<Uint8List?> readFile(String path) async {
    try {
      final file = File(path);
      if (!await file.exists()) return null;
      return await file.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  Future<void> deletePaths(Iterable<String?> paths) async {
    for (final path in paths) {
      if (path == null || path.isEmpty) continue;
      try {
        final file = File(path);
        if (await file.exists()) await file.delete();
      } catch (_) {
        // A failed cleanup must not fail the synchronization that succeeded.
      }
    }
  }

  void _validateFileName(String fileName) {
    if (!RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._-]*$').hasMatch(fileName)) {
      throw ArgumentError('Unsafe evidence file name: $fileName');
    }
  }
}
