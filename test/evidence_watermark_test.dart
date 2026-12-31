import 'package:flutter_test/flutter_test.dart';

import 'package:dispatch_tracking/core/constants/enums.dart';
import 'package:dispatch_tracking/core/utils/app_time.dart';
import 'package:dispatch_tracking/features/evidence/domain/evidence_models.dart';
import 'package:dispatch_tracking/features/evidence/domain/evidence_watermark.dart';

void main() {
  final uploadTime = DateTime(2026, 5, 1, 12, 34, 56);

  group('Watermark honesty rules', () {
    test('camera capture uses the app-recorded time and fix', () {
      final lines = buildWatermarkLines(
        metadata: CaptureMetadata.camera(
          capturedAt: DateTime(2026, 5, 1, 12, 30),
          uploadTime: uploadTime,
          captureGps: GpsFix(
            latitude: -6.2,
            longitude: 106.8,
            accuracyMeters: 5,
            timestamp: DateTime(2026, 5, 1, 12, 30),
          ),
          captureAddress: 'Jl. Contoh No. 1, Jakarta',
        ),
        source: EvidenceSource.camera,
        evidenceType: EvidenceType.PICKUP,
        taskId: 'task-1',
        driverName: 'Budi',
        uploadTime: uploadTime,
      );

      expect(lines.first, contains('KAMERA'));
      expect(lines.any((line) => line.contains('(kamera)')), isTrue);
      expect(
        lines.any(
          (line) => line.contains('GPS capture: -6.200000, 106.800000'),
        ),
        isTrue,
      );
      expect(
        lines.any((line) => line.contains('akurasi perkiraan 5 m')),
        isTrue,
      );
      expect(lines, contains('Alamat: Jl. Contoh No. 1, Jakarta'));
      expect(
        lines.any((line) => line.startsWith('Diunggah:')),
        isFalse,
        reason: 'camera evidence shows one shutter timestamp only',
      );
      expect(lines.any((line) => line.contains('Lokasi unggah')), isFalse);
    });

    test('gallery keeps EXIF capture time and separates upload location', () {
      final lines = buildWatermarkLines(
        metadata: CaptureMetadata(
          capturedAt: DateTime(2024, 4, 20, 9, 15, 3),
          captureTimeSource: CaptureTimeSource.exifOriginal,
          exifDateTimeOriginal: '2024:04:20 09:15:03',
          captureGps: const GpsFix(
            latitude: -6.1,
            longitude: 106.7,
            accuracyMeters: 12,
          ),
          captureAddress: 'Jl. Lama No. 2, Bandung',
          uploadGps: const GpsFix(
            latitude: -6.3,
            longitude: 106.9,
            accuracyMeters: 8,
            isUploadTime: true,
          ),
          uploadTime: uploadTime,
        ),
        source: EvidenceSource.gallery,
        evidenceType: EvidenceType.DELIVERY,
        taskId: 'task-2',
        driverName: 'Sari',
        uploadTime: uploadTime,
      );

      expect(lines.first, contains('GALERI'));
      expect(
        lines.any(
          (line) =>
              line.contains('EXIF') &&
              line.contains('zona waktu tidak diketahui'),
        ),
        isTrue,
      );
      expect(
        lines.any((line) => line.contains('GPS capture: -6.100000')),
        isTrue,
      );
      expect(lines, contains('Alamat: Jl. Lama No. 2, Bandung'));
      expect(
        lines.any(
          (line) =>
              line.contains('Lokasi unggah: -6.300000') &&
              line.contains('saat unggah'),
        ),
        isTrue,
      );
      // The upload time must never be presented as the photo capture time.
      expect(
        lines.any(
          (line) =>
              line.contains('Waktu capture') && line.contains('2026-05-01'),
        ),
        isFalse,
      );
    });

    test('missing metadata is stated explicitly, never fabricated', () {
      final lines = buildWatermarkLines(
        metadata: CaptureMetadata.gallery(uploadTime: uploadTime),
        source: EvidenceSource.gallery,
        evidenceType: EvidenceType.PICKUP,
        taskId: 'task-3',
        driverName: '',
        uploadTime: uploadTime,
      );

      expect(lines, contains('Waktu capture: tidak tersedia'));
      expect(lines, contains('GPS capture: tidak tersedia'));
      expect(lines, contains('Lokasi unggah: tidak tersedia'));
      expect(lines, contains('Alamat: tidak tersedia'));
      expect(lines, contains('Driver: tidak diketahui'));
      expect(
        lines.any((line) => line.contains('0.000000')),
        isFalse,
        reason: 'missing GPS must not fall back to 0,0',
      );
    });

    test('camera without a fix says GPS tidak tersedia', () {
      final lines = buildWatermarkLines(
        metadata: CaptureMetadata.camera(
          capturedAt: uploadTime.subtract(const Duration(minutes: 1)),
          uploadTime: uploadTime,
        ),
        source: EvidenceSource.camera,
        evidenceType: EvidenceType.PICKUP,
        taskId: 'task-4',
        driverName: 'Budi',
        uploadTime: uploadTime,
      );

      expect(lines, contains('GPS capture: tidak tersedia'));
    });
  });

  group('Watermark typography, timezone and disclosure', () {
    List<String> cameraLines({
      double accuracy = 7,
      double target = 10,
      DateTime? gpsTimestamp,
    }) {
      return buildWatermarkLines(
        metadata: CaptureMetadata.camera(
          capturedAt: uploadTime,
          uploadTime: uploadTime,
          captureGps: GpsFix(
            latitude: -6.2,
            longitude: 106.8,
            accuracyMeters: accuracy,
            timestamp: gpsTimestamp ?? uploadTime,
          ),
          accuracyTargetMeters: target,
        ),
        source: EvidenceSource.camera,
        evidenceType: EvidenceType.PICKUP,
        taskId: 'task-1',
        driverName: 'Budi',
        uploadTime: uploadTime,
      );
    }

    test('GPS fix time is rendered in device-local time', () {
      final utcFix = DateTime.utc(2026, 5, 1, 5, 30);
      final lines = cameraLines(gpsTimestamp: utcFix);
      final expected = AppTime.format(utcFix, 'yyyy-MM-dd HH:mm:ss');

      expect(lines.any((line) => line.contains('@ $expected')), isTrue);
      if (expected != '2026-05-01 05:30:00') {
        expect(
          lines.any((line) => line.contains('@ 2026-05-01 05:30:00')),
          isFalse,
          reason: 'the raw UTC fix time must not be displayed',
        );
      }
    });

    test('a fix worse than the target discloses limited precision', () {
      final lines = cameraLines(accuracy: 25, target: 10);
      expect(
        lines.any(
          (line) =>
              line.contains('akurasi perkiraan 25 m') &&
              line.contains('presisi terbatas'),
        ),
        isTrue,
      );
    });

    test('a fix within the target has no limited-precision marker', () {
      final lines = cameraLines(accuracy: 7, target: 10);
      expect(lines.any((line) => line.contains('presisi terbatas')), isFalse);
    });

    test('camera has exactly one capture timestamp heading', () {
      final lines = cameraLines();
      expect(
        lines.where((line) => line.startsWith('Waktu capture:')).length,
        1,
      );
      expect(lines.any((line) => line.startsWith('Diunggah:')), isFalse);
    });

    test('font size scales with image resolution', () {
      expect(watermarkFontSizeFor(400), 14);
      expect(watermarkFontSizeFor(1200), 24);
      expect(watermarkFontSizeFor(2000), 48);
      expect(
        watermarkLineHeightFor(48),
        greaterThan(watermarkLineHeightFor(14)),
      );
    });

    test('line width budget scales with width and font size', () {
      final small = watermarkMaxCharsFor(imageWidth: 800, fontSize: 14);
      final large = watermarkMaxCharsFor(imageWidth: 1600, fontSize: 24);
      expect(large, greaterThan(small));
      expect(watermarkPaddingFor(1600), greaterThan(watermarkPaddingFor(800)));
    });

    test('long addresses wrap without exceeding the budget', () {
      final longAddress = 'Alamat: ${'Jalan Panjang ' * 40}';
      final wrapped = wrapWatermarkLines([longAddress], 40);

      expect(wrapped.length, greaterThan(1));
      expect(wrapped.every((line) => line.length <= 40), isTrue);
    });
  });
}
