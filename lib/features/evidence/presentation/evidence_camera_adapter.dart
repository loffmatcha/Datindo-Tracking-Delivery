import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

/// Why the in-app camera could not be started.
enum CameraStartupFailure { permissionDenied, unavailable, initialization }

class CameraStartupException implements Exception {
  final CameraStartupFailure kind;
  final String message;

  const CameraStartupException(this.kind, this.message);

  @override
  String toString() => message;
}

/// Thin seam over the `camera` plugin so lifecycle, permission and capture
/// behaviour can be unit tested without a device.
abstract class EvidenceCameraAdapter {
  Future<void> initialize();

  Widget buildPreview();

  Future<Uint8List> takePicture();

  Future<void> dispose();

  bool get isInitialized;
}

typedef EvidenceCameraAdapterFactory = Future<EvidenceCameraAdapter> Function();

/// Production adapter backed by a single back-facing `CameraController`.
class PluginEvidenceCameraAdapter implements EvidenceCameraAdapter {
  PluginEvidenceCameraAdapter(this.description);

  final CameraDescription description;
  CameraController? _controller;

  @override
  bool get isInitialized => _controller?.value.isInitialized ?? false;

  @override
  Future<void> initialize() async {
    final controller = CameraController(
      description,
      ResolutionPreset.high,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.jpeg,
    );
    await controller.initialize();
    _controller = controller;
  }

  @override
  Widget buildPreview() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return const ColoredBox(color: Colors.black);
    }
    return CameraPreview(controller);
  }

  @override
  Future<Uint8List> takePicture() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      throw const CameraStartupException(
        CameraStartupFailure.initialization,
        'Kamera belum siap.',
      );
    }
    final file = await controller.takePicture();
    return file.readAsBytes();
  }

  @override
  Future<void> dispose() async {
    final controller = _controller;
    _controller = null;
    try {
      await controller?.dispose();
    } catch (_) {
      // A disposed CameraX controller can throw; the screen is already leaving.
    }
  }
}

/// Default factory used by the camera screen. Requests/observes permission as
/// part of `CameraController.initialize()` (the camera plugin handles the
/// runtime prompt on Android).
Future<EvidenceCameraAdapter> createPluginCameraAdapter() async {
  try {
    final cameras = await availableCameras();
    if (cameras.isEmpty) {
      throw const CameraStartupException(
        CameraStartupFailure.unavailable,
        'Kamera tidak tersedia pada perangkat ini.',
      );
    }
    final description = cameras.firstWhere(
      (camera) => camera.lensDirection == CameraLensDirection.back,
      orElse: () => cameras.first,
    );
    final adapter = PluginEvidenceCameraAdapter(description);
    await adapter.initialize();
    return adapter;
  } on CameraStartupException {
    rethrow;
  } on CameraException catch (error) {
    throw _mapCameraException(error);
  } catch (_) {
    throw const CameraStartupException(
      CameraStartupFailure.initialization,
      'Kamera gagal dimulai. Coba lagi.',
    );
  }
}

CameraStartupException _mapCameraException(CameraException error) {
  final code = '${error.code} ${error.description ?? ''}'.toLowerCase();
  if (code.contains('permission') ||
      code.contains('denied') ||
      code.contains('access') ||
      code.contains('restricted')) {
    return const CameraStartupException(
      CameraStartupFailure.permissionDenied,
      'Izin kamera ditolak. Aktifkan izin kamera dari pengaturan aplikasi.',
    );
  }
  if (code.contains('notfound') ||
      code.contains('not_found') ||
      code.contains('unavailable') ||
      code.contains('no camera')) {
    return const CameraStartupException(
      CameraStartupFailure.unavailable,
      'Kamera tidak ditemukan pada perangkat ini.',
    );
  }
  return const CameraStartupException(
    CameraStartupFailure.initialization,
    'Kamera gagal dimulai. Coba lagi.',
  );
}
