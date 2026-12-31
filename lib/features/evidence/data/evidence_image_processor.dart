import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;

import 'package:dispatch_tracking/core/constants/enums.dart';
import 'package:dispatch_tracking/features/evidence/domain/evidence_failure.dart';
import 'package:dispatch_tracking/features/evidence/domain/evidence_models.dart';
import 'package:dispatch_tracking/features/evidence/domain/evidence_watermark.dart';

/// Result of validating, normalizing, watermarking and encoding evidence.
class ProcessedEvidence {
  final Uint8List bytes;
  final String mimeType;
  final String sha256;
  final int width;
  final int height;
  final CaptureMetadata metadata;

  const ProcessedEvidence({
    required this.bytes,
    required this.mimeType,
    required this.sha256,
    required this.width,
    required this.height,
    required this.metadata,
  });
}

/// EXIF values extracted from the decoded source image.
class ExtractedExif {
  final DateTime? capturedAt;
  final String? rawDateTimeOriginal;
  final GpsFix? gps;

  const ExtractedExif({this.capturedAt, this.rawDateTimeOriginal, this.gps});

  bool get isEmpty => capturedAt == null && gps == null;
}

/// Decodes, validates, normalizes, watermarks and re-encodes evidence images.
///
/// The output is always a JPEG that fits the private bucket contract (≤5 MB,
/// `image/jpeg`). HEIC/AVIF and other formats the pure-Dart decoder cannot
/// process are rejected explicitly — never mislabeled as JPEG.
class EvidenceImageProcessor {
  static const int defaultMaxDimension = 1600;
  static const int defaultMaxBytes = 5242880; // 5 MB bucket limit
  static const int maxSourceBytes = 25 * 1024 * 1024;

  final int maxDimension;
  final int maxBytes;

  const EvidenceImageProcessor({
    this.maxDimension = defaultMaxDimension,
    this.maxBytes = defaultMaxBytes,
  });

  Future<ProcessedEvidence> process({
    required Uint8List sourceBytes,
    required EvidenceSource source,
    required CaptureMetadata metadata,
    required String taskId,
    required EvidenceType evidenceType,
    required String driverId,
    required String driverName,
  }) async {
    if (sourceBytes.isEmpty) {
      throw const EvidenceException(
        'Berkas bukti kosong.',
        kind: EvidenceFailureKind.unreadableImage,
      );
    }
    if (sourceBytes.length > maxSourceBytes) {
      throw const EvidenceException(
        'Ukuran berkas sumber terlalu besar untuk diproses.',
        kind: EvidenceFailureKind.tooLarge,
      );
    }

    final detected = detectImageMime(sourceBytes);
    if (detected == 'image/heic' || detected == 'image/avif') {
      throw const EvidenceException(
        'Format HEIC/AVIF belum didukung. Pilih foto JPEG, PNG, atau WebP.',
        kind: EvidenceFailureKind.unsupportedFormat,
      );
    }
    if (detected == null) {
      throw const EvidenceException(
        'Berkas bukan gambar yang didukung (JPEG, PNG, atau WebP).',
        kind: EvidenceFailureKind.unsupportedFormat,
      );
    }

    final decoded = img.decodeImage(sourceBytes);
    if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
      throw const EvidenceException(
        'Gambar tidak dapat dibaca. Coba ambil ulang foto.',
        kind: EvidenceFailureKind.unreadableImage,
      );
    }

    final exif = extractExif(decoded);
    final resolved = _resolveMetadata(metadata, source, exif);

    if (decoded.width < 120 || decoded.height < 120) {
      throw const EvidenceException(
        'Gambar terlalu kecil untuk memuat watermark bukti yang terbaca.',
        kind: EvidenceFailureKind.unreadableImage,
      );
    }

    // Normalize orientation before anything is drawn or resized.
    final oriented = img.bakeOrientation(decoded);
    final resized = _resize(oriented);
    final watermarked = _applyWatermark(
      resized,
      metadata: resolved,
      source: source,
      evidenceType: evidenceType,
      taskId: taskId,
      driverName: driverName,
    );
    final encoded = _encodeWithinLimit(watermarked);

    // Verify the output really is a JPEG, not just named like one.
    if (detectImageMime(encoded) != 'image/jpeg') {
      throw const EvidenceException(
        'Gagal menghasilkan gambar JPEG yang valid.',
        kind: EvidenceFailureKind.unreadableImage,
      );
    }

    final digest = sha256.convert(encoded).toString();
    return ProcessedEvidence(
      bytes: encoded,
      mimeType: 'image/jpeg',
      sha256: digest,
      width: resized.width,
      height: resized.height,
      metadata: resolved.copyWith(),
    );
  }

  CaptureMetadata _resolveMetadata(
    CaptureMetadata metadata,
    EvidenceSource source,
    ExtractedExif exif,
  ) {
    if (source == EvidenceSource.camera) {
      // Camera capture metadata is recorded by the app at capture time. EXIF
      // is deliberately not used to fill a missing fix: an old EXIF position
      // must not be presented as a current capture location.
      return metadata;
    }

    var resolved = metadata;
    if (resolved.capturedAt == null && exif.capturedAt != null) {
      resolved = resolved.copyWith(
        capturedAt: exif.capturedAt,
        captureTimeSource: CaptureTimeSource.exifOriginal,
        exifDateTimeOriginal: exif.rawDateTimeOriginal,
      );
    }
    if (resolved.captureGps == null && exif.gps != null) {
      resolved = resolved.copyWith(captureGps: exif.gps);
    }
    return resolved;
  }

  img.Image _resize(img.Image image) {
    final longest = math.max(image.width, image.height);
    if (longest <= maxDimension) return image;
    final scale = maxDimension / longest;
    final width = math.max(1, (image.width * scale).round());
    final height = math.max(1, (image.height * scale).round());
    return img.copyResize(
      image,
      width: width,
      height: height,
      interpolation: img.Interpolation.linear,
    );
  }

  img.Image _applyWatermark(
    img.Image image, {
    required CaptureMetadata metadata,
    required EvidenceSource source,
    required EvidenceType evidenceType,
    required String taskId,
    required String driverName,
  }) {
    var lines = buildWatermarkLines(
      metadata: metadata,
      source: source,
      evidenceType: evidenceType,
      taskId: taskId,
      driverName: driverName,
      uploadTime: metadata.uploadTime,
    );

    final longestSide = math.max(image.width, image.height);
    var fontSize = watermarkFontSizeFor(longestSide);
    var padding = watermarkPaddingFor(image.width);
    var lineHeight = watermarkLineHeightFor(fontSize);
    var maxChars = watermarkMaxCharsFor(
      imageWidth: image.width,
      fontSize: fontSize,
    );
    var wrapped = wrapWatermarkLines(lines, maxChars);

    double contentHeight() => padding * 2.0 + wrapped.length * lineHeight;

    // Prefer a panel that covers at most ~55% of the photo. Step down one
    // proportional size if a long address makes the block too tall.
    const fontSizes = <int>[48, 24, 14];
    var fontIndex = fontSizes.indexOf(fontSize);
    if (fontIndex < 0) fontIndex = fontSizes.length - 1;
    while (contentHeight() > image.height * 0.55 &&
        fontIndex < fontSizes.length - 1) {
      fontIndex++;
      fontSize = fontSizes[fontIndex];
      padding = watermarkPaddingFor(image.width);
      lineHeight = watermarkLineHeightFor(fontSize);
      maxChars = watermarkMaxCharsFor(
        imageWidth: image.width,
        fontSize: fontSize,
      );
      wrapped = wrapWatermarkLines(lines, maxChars);
    }

    // Absolute overflow guard: truncate only the address, never the task,
    // capture time, GPS, accuracy, or driver identity.
    if (contentHeight() > image.height) {
      lines = lines.map((line) {
        if (!line.startsWith('Alamat: ')) return line;
        final limit = math.max(24, maxChars * 3);
        if (line.length <= limit) return line;
        return '${line.substring(0, limit - 3)}...';
      }).toList();
      wrapped = wrapWatermarkLines(lines, maxChars);
    }

    // Final safety: shrink line spacing, never the text size, so nothing is
    // clipped on an unusually short image.
    while (contentHeight() > image.height && lineHeight > fontSize) {
      lineHeight--;
    }

    final bandHeight = math.min(image.height, contentHeight().round());
    final top = image.height - bandHeight;

    // Bottom-only, semi-transparent dark panel with white high-contrast text.
    img.fillRect(
      image,
      x1: 0,
      y1: top,
      x2: image.width - 1,
      y2: image.height - 1,
      color: img.ColorRgba8(0, 0, 0, 170),
    );

    final font = fontSize >= 48
        ? img.arial48
        : fontSize >= 24
        ? img.arial24
        : img.arial14;

    var y = top + padding;
    for (final line in wrapped) {
      if (y + lineHeight > image.height) break;
      img.drawString(
        image,
        line,
        font: font,
        x: padding,
        y: y,
        color: img.ColorRgba8(255, 255, 255, 255),
      );
      y += lineHeight;
    }
    return image;
  }

  Uint8List _encodeWithinLimit(img.Image image) {
    var working = image;
    var quality = 88;
    var encoded = img.encodeJpg(working, quality: quality);

    var guard = 0;
    while (encoded.length > maxBytes && guard < 10) {
      guard++;
      if (quality > 48) {
        quality -= 8;
      } else {
        final scale = 0.85;
        final width = math.max(1, (working.width * scale).round());
        final height = math.max(1, (working.height * scale).round());
        working = img.copyResize(
          working,
          width: width,
          height: height,
          interpolation: img.Interpolation.linear,
        );
      }
      encoded = img.encodeJpg(working, quality: quality);
    }

    if (encoded.length > maxBytes) {
      throw const EvidenceException(
        'Gambar tidak dapat dikompresi di bawah batas 5 MB.',
        kind: EvidenceFailureKind.tooLarge,
      );
    }
    return encoded;
  }

  // ──────────────────────────────────────────────────────────────────
  // MIME detection (actual bytes, not the file extension)
  // ──────────────────────────────────────────────────────────────────

  static String? detectImageMime(Uint8List bytes) {
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'image/jpeg';
    }
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      return 'image/png';
    }
    if (bytes.length >= 12 &&
        _ascii(bytes, 0, 4) == 'RIFF' &&
        _ascii(bytes, 8, 4) == 'WEBP') {
      return 'image/webp';
    }
    if (bytes.length >= 12 && _ascii(bytes, 4, 4) == 'ftyp') {
      final brand = _ascii(bytes, 8, 4);
      if (const {
        'heic',
        'heix',
        'hevc',
        'hevx',
        'mif1',
        'msf1',
      }.contains(brand)) {
        return 'image/heic';
      }
      if (const {'avif', 'avis'}.contains(brand)) {
        return 'image/avif';
      }
    }
    return null;
  }

  static String _ascii(Uint8List bytes, int offset, int length) {
    final end = math.min(bytes.length, offset + length);
    return String.fromCharCodes(bytes.sublist(offset, end));
  }

  // ──────────────────────────────────────────────────────────────────
  // EXIF
  // ──────────────────────────────────────────────────────────────────

  static ExtractedExif extractExif(img.Image image) {
    if (!image.hasExif) return const ExtractedExif();

    final exif = image.exif;
    final raw =
        _ifdString(exif.exifIfd, 0x9003) ?? _ifdString(exif.imageIfd, 0x0132);
    final capturedAt = _parseExifDateTime(raw);
    final gps = _parseExifGps(exif.gpsIfd);

    return ExtractedExif(
      capturedAt: capturedAt,
      rawDateTimeOriginal: raw,
      gps: gps,
    );
  }

  static String? _ifdString(img.IfdDirectory ifd, int tag) {
    final value = ifd[tag];
    if (value == null) return null;
    final text = value.toString().replaceAll('\u0000', '').trim();
    return text.isEmpty ? null : text;
  }

  static DateTime? _parseExifDateTime(String? raw) {
    if (raw == null) return null;
    final match = RegExp(r'^(\d{4}):(\d{2}):(\d{2})[ T](\d{2}):(\d{2}):(\d{2})')
        .firstMatch(raw.trim());
    if (match == null) return null;
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final hour = int.parse(match.group(4)!);
    final minute = int.parse(match.group(5)!);
    final second = int.parse(match.group(6)!);
    if (year < 1900 ||
        month < 1 ||
        month > 12 ||
        day < 1 ||
        day > 31 ||
        hour > 23 ||
        minute > 59 ||
        second > 59) {
      return null;
    }
    // EXIF has no timezone in DateTimeOriginal; keep it as recorded and label
    // it as EXIF (timezone unknown) in the watermark instead of inventing UTC.
    return DateTime(year, month, day, hour, minute, second);
  }

  static DateTime? _parseExifDateOnly(String? raw) {
    if (raw == null) return null;
    final match = RegExp(r'^(\d{4}):(\d{2}):(\d{2})').firstMatch(raw.trim());
    if (match == null) return null;
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    if (year < 1900 || month < 1 || month > 12 || day < 1 || day > 31) {
      return null;
    }
    return DateTime.utc(year, month, day);
  }

  static GpsFix? _parseExifGps(img.IfdDirectory gps) {
    final latRef = gps[0x0001]?.toString().trim().toUpperCase();
    final lngRef = gps[0x0003]?.toString().trim().toUpperCase();
    if (latRef != 'N' && latRef != 'S') return null;
    if (lngRef != 'E' && lngRef != 'W') return null;

    final lat = _gpsDegrees(gps[0x0002]);
    final lng = _gpsDegrees(gps[0x0004]);
    if (lat == null || lng == null) return null;

    final signedLat = latRef == 'S' ? -lat : lat;
    final signedLng = lngRef == 'W' ? -lng : lng;
    if (signedLat.abs() > 90 || signedLng.abs() > 180) return null;

    final accuracy = _finite(gps[0x001F]?.toDouble());
    final timestamp = _parseGpsTimestamp(gps);

    final fix = GpsFix(
      latitude: signedLat,
      longitude: signedLng,
      accuracyMeters: accuracy != null && accuracy > 0 ? accuracy : null,
      timestamp: timestamp,
    );
    return fix.isValid ? fix : null;
  }

  static double? _gpsDegrees(img.IfdValue? value) {
    if (value == null) return null;
    if (value.length >= 3) {
      final degrees = value.toRational(0).toDouble();
      final minutes = value.toRational(1).toDouble();
      final seconds = value.toRational(2).toDouble();
      if (!degrees.isFinite || !minutes.isFinite || !seconds.isFinite) {
        return null;
      }
      return degrees + minutes / 60 + seconds / 3600;
    }
    return _finite(value.toDouble());
  }

  static DateTime? _parseGpsTimestamp(img.IfdDirectory gps) {
    final date = _parseExifDateOnly(_ifdString(gps, 0x001D));
    final time = gps[0x0007];
    if (date == null || time == null || time.length < 3) return null;
    final hour = time.toRational(0).toDouble();
    final minute = time.toRational(1).toDouble();
    final second = time.toRational(2).toDouble();
    if (!hour.isFinite || !minute.isFinite || !second.isFinite) return null;
    if (hour > 23 || minute > 59 || second > 60) return null;
    return DateTime.utc(
      date.year,
      date.month,
      date.day,
      hour.round(),
      minute.round(),
      second.floor(),
    );
  }

  static double? _finite(double? value) =>
      value != null && value.isFinite ? value : null;
}
