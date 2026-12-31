import 'dart:math' as math;

import 'package:dispatch_tracking/core/constants/enums.dart';
import 'package:dispatch_tracking/core/utils/app_time.dart';
import 'package:dispatch_tracking/features/evidence/domain/evidence_models.dart';

/// Builds the human-readable watermark text that is baked into the JPEG.
///
/// Kept pure so the honesty rules (missing EXIF/GPS, camera vs gallery,
/// upload-time location) can be unit tested without decoding pixels.
List<String> buildWatermarkLines({
  required CaptureMetadata metadata,
  required EvidenceSource source,
  required EvidenceType evidenceType,
  required String taskId,
  required String driverName,
  required DateTime uploadTime,
}) {
  const dateFormat = 'yyyy-MM-dd HH:mm:ss';

  final lines = <String>[
    'BUKTI ${evidenceType.displayName.toUpperCase()} - '
        '${source.label.toUpperCase()}',
    // 'Task: $taskId',
    'Driver: ${driverName.trim().isEmpty ? 'tidak diketahui' : driverName.trim()}',
  ];

  final capturedAt = metadata.capturedAt;
  if (capturedAt == null) {
    lines.add('Waktu foto: tidak tersedia');
  } else if (metadata.captureTimeSource == CaptureTimeSource.exifOriginal) {
    lines.add(
      'Waktu foto: ${AppTime.format(capturedAt, dateFormat)} '
      '(EXIF, zona waktu tidak diketahui)',
    );
  } else {
    lines.add(
      'Waktu foto: ${AppTime.format(capturedAt, dateFormat)} (kamera)',
    );
  }

  final captureGps = metadata.captureGps;
  if (captureGps == null || !captureGps.isValid) {
    lines.add('Lokasi GPS: tidak tersedia');
  } else {
    final accuracy = captureGps.accuracyMeters;
    final accuracyText = accuracy == null
        ? 'akurasi tidak tersedia'
        : accuracy > metadata.accuracyTargetMeters
        ? 'akurasi perkiraan ${accuracy.toStringAsFixed(0)} m, '
              'presisi terbatas'
        : 'akurasi perkiraan ${accuracy.toStringAsFixed(0)} m';
    final timeText = captureGps.timestamp == null
        ? ''
        : ' @ ${AppTime.format(captureGps.timestamp!, dateFormat)}';
    lines.add(
      'Lokasi GPS: ${captureGps.latitude.toStringAsFixed(6)}, '
      '${captureGps.longitude.toStringAsFixed(6)} ($accuracyText)$timeText',
    );
  }

  if (source == EvidenceSource.gallery) {
    final uploadGps = metadata.uploadGps;
    if (uploadGps == null || !uploadGps.isValid) {
      lines.add('Lokasi saat kirim: tidak tersedia');
    } else {
      final accuracy = uploadGps.accuracyMeters;
      final accuracyText = accuracy == null
          ? 'akurasi tidak tersedia'
          : 'akurasi perkiraan ${accuracy.toStringAsFixed(0)} m';
      lines.add(
        'Lokasi saat kirim: ${uploadGps.latitude.toStringAsFixed(6)}, '
        '${uploadGps.longitude.toStringAsFixed(6)} ($accuracyText, saat unggah)',
      );
    }
  }

  final address = metadata.captureAddress?.trim();
  lines.add(
    address == null || address.isEmpty
        ? 'Alamat: tidak tersedia'
        : 'Alamat: $address',
  );

  // Camera evidence is a single shutter snapshot: the capture timestamp is the
  // only time shown, so the live overlay and the baked watermark agree. Gallery
  // evidence additionally records when it was uploaded.
  if (source == EvidenceSource.gallery) {
    lines.add('Diunggah: ${AppTime.format(uploadTime, dateFormat)}');
  }
  return lines;
}

/// Proportional watermark typography. The processed image is capped at 1600px
/// by default, so a typical camera photo uses the 24px font; larger images
/// (when a higher cap is configured) use 48px, and small images use 14px.
int watermarkFontSizeFor(int longestSide) {
  if (longestSide >= 1800) return 48;
  if (longestSide >= 900) return 24;
  return 14;
}

int watermarkLineHeightFor(int fontSize) {
  return fontSize + (fontSize >= 24 ? 10 : 6);
}

int watermarkPaddingFor(int imageWidth) {
  return math.max(10, (imageWidth * 0.025).round());
}

int watermarkMaxCharsFor({required int imageWidth, required int fontSize}) {
  final padding = watermarkPaddingFor(imageWidth);
  final usable = math.max(40, imageWidth - padding * 2);
  final approximateCharWidth = math.max(6.0, fontSize * 0.58);
  return math.max(16, (usable / approximateCharWidth).floor());
}

/// Wraps watermark lines to [maxChars], preserving words where possible and
/// hard-splitting a single over-long token. Pure so layout rules are testable.
List<String> wrapWatermarkLines(List<String> lines, int maxChars) {
  final safeMax = maxChars < 8 ? 8 : maxChars;
  final out = <String>[];
  for (final line in lines) {
    if (line.length <= safeMax) {
      out.add(line);
      continue;
    }
    final words = line.split(' ');
    final wrapped = <String>[];
    var current = '';
    for (final word in words) {
      if (current.isEmpty) {
        current = word;
      } else if (current.length + 1 + word.length <= safeMax) {
        current = '$current $word';
      } else {
        wrapped.add(current);
        current = word;
      }
    }
    if (current.isNotEmpty) wrapped.add(current);

    for (final segment in wrapped) {
      if (segment.length <= safeMax) {
        out.add(segment);
      } else {
        for (var i = 0; i < segment.length; i += safeMax) {
          out.add(
            segment.substring(
              i,
              i + safeMax > segment.length ? segment.length : i + safeMax,
            ),
          );
        }
      }
    }
  }
  return out;
}
