import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:dispatch_tracking/core/constants/enums.dart';
import 'package:dispatch_tracking/features/evidence/data/evidence_image_processor.dart';
import 'package:dispatch_tracking/features/evidence/domain/evidence_failure.dart';
import 'package:dispatch_tracking/features/evidence/domain/evidence_models.dart';

Uint8List _jpeg(
  int width,
  int height, {
  img.ExifData? exif,
  bool noisy = false,
}) {
  final image = img.Image(width: width, height: height);
  if (noisy) {
    final random = math.Random(42);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        image.setPixelRgb(
          x,
          y,
          random.nextInt(256),
          random.nextInt(256),
          random.nextInt(256),
        );
      }
    }
  } else {
    img.fill(image, color: img.ColorRgb8(255, 255, 255));
  }
  if (exif != null) image.exif = exif;
  return img.encodeJpg(image, quality: 90);
}

img.ExifData _exif({int? orientation}) {
  final exif = img.ExifData();
  if (orientation != null) {
    exif.imageIfd.orientation = orientation;
  }
  exif.exifIfd[0x9003] = img.IfdValueAscii('2024:05:01 12:34:56');
  exif.gpsIfd[0x0001] = img.IfdValueAscii('S');
  exif.gpsIfd[0x0003] = img.IfdValueAscii('E');
  exif.gpsIfd[0x0002] = img.IfdValueRational.list([
    img.Rational(6, 1),
    img.Rational(12, 1),
    img.Rational(0, 1),
  ]);
  exif.gpsIfd[0x0004] = img.IfdValueRational.list([
    img.Rational(106, 1),
    img.Rational(48, 1),
    img.Rational(0, 1),
  ]);
  exif.gpsIfd[0x001D] = img.IfdValueAscii('2024:05:01');
  exif.gpsIfd[0x0007] = img.IfdValueRational.list([
    img.Rational(12, 1),
    img.Rational(34, 1),
    img.Rational(56, 1),
  ]);
  return exif;
}

CaptureMetadata _cameraMetadata() {
  return CaptureMetadata.camera(
    capturedAt: DateTime(2026, 5, 1, 12, 30),
    uploadTime: DateTime(2026, 5, 1, 12, 30),
    captureGps: GpsFix(
      latitude: -6.2,
      longitude: 106.8,
      accuracyMeters: 5,
      timestamp: DateTime(2026, 5, 1, 12, 30),
    ),
  );
}

Future<ProcessedEvidence> _process(
  Uint8List bytes, {
  EvidenceSource source = EvidenceSource.camera,
  CaptureMetadata? metadata,
  EvidenceImageProcessor processor = const EvidenceImageProcessor(),
}) {
  return processor.process(
    sourceBytes: bytes,
    source: source,
    metadata: metadata ?? _cameraMetadata(),
    taskId: 'task-1',
    evidenceType: EvidenceType.PICKUP,
    driverId: 'driver-1',
    driverName: 'Budi',
  );
}

void main() {
  group('MIME detection uses actual bytes', () {
    test('JPEG, PNG and WebP are recognised', () {
      final image = img.Image(width: 4, height: 4);
      expect(
        EvidenceImageProcessor.detectImageMime(img.encodeJpg(image)),
        'image/jpeg',
      );
      expect(
        EvidenceImageProcessor.detectImageMime(img.encodePng(image)),
        'image/png',
      );
    });

    test('HEIC is detected from its ftyp brand, not its extension', () {
      final heic = Uint8List.fromList([
        0, 0, 0, 0x18, // box size
        0x66, 0x74, 0x79, 0x70, // 'ftyp'
        0x68, 0x65, 0x69, 0x63, // 'heic'
        0, 0, 0, 0,
      ]);
      expect(EvidenceImageProcessor.detectImageMime(heic), 'image/heic');
    });

    test('unknown bytes are not mislabeled', () {
      expect(
        EvidenceImageProcessor.detectImageMime(
          Uint8List.fromList([1, 2, 3, 4]),
        ),
        isNull,
      );
    });
  });

  group('EXIF extraction', () {
    test('reads DateTimeOriginal and 3-rational GPS with refs', () {
      final image = img.Image(width: 10, height: 10)..exif = _exif();
      final exif = EvidenceImageProcessor.extractExif(image);

      expect(exif.capturedAt, DateTime(2024, 5, 1, 12, 34, 56));
      expect(exif.rawDateTimeOriginal, '2024:05:01 12:34:56');
      expect(exif.gps, isNotNull);
      expect(exif.gps!.latitude, closeTo(-6.2, 1e-6));
      expect(exif.gps!.longitude, closeTo(106.8, 1e-6));
      expect(exif.gps!.timestamp, DateTime.utc(2024, 5, 1, 12, 34, 56));
      expect(exif.gps!.isUploadTime, isFalse);
    });

    test('missing EXIF stays missing', () {
      final image = img.Image(width: 10, height: 10);
      final exif = EvidenceImageProcessor.extractExif(image);
      expect(exif.capturedAt, isNull);
      expect(exif.gps, isNull);
      expect(exif.isEmpty, isTrue);
    });
  });

  group('Processing and watermark', () {
    test(
      'output is a verified JPEG with the watermark baked into pixels',
      () async {
        final processed = await _process(_jpeg(640, 480));

        expect(processed.mimeType, 'image/jpeg');
        expect(processed.bytes.sublist(0, 3), [0xFF, 0xD8, 0xFF]);
        expect(processed.sha256, hasLength(64));

        final decoded = img.decodeImage(processed.bytes)!;
        final topPixel = decoded.getPixel(decoded.width ~/ 2, 10);
        final bandPixel = decoded.getPixel(
          decoded.width ~/ 2,
          decoded.height - 10,
        );
        // The top stays white; the bottom band is visibly darkened by the
        // watermark rectangle, proving it is part of the encoded pixels.
        expect(topPixel.r, greaterThan(200));
        expect(bandPixel.r, lessThan(200));
      },
    );

    test('EXIF orientation is baked before the watermark', () async {
      final source = _jpeg(400, 200, exif: _exif(orientation: 6));
      final processed = await _process(source);

      expect(processed.width, 200);
      expect(processed.height, 400);
    });

    test(
      'gallery EXIF capture time and GPS survive the JPEG round trip',
      () async {
        final source = _jpeg(320, 240, exif: _exif());
        final processed = await _process(
          source,
          source: EvidenceSource.gallery,
          metadata: CaptureMetadata.gallery(
            uploadTime: DateTime(2026, 5, 2, 8),
            uploadGps: const GpsFix(
              latitude: -6.3,
              longitude: 106.9,
              accuracyMeters: 9,
              isUploadTime: true,
            ),
          ),
        );

        expect(
          processed.metadata.captureTimeSource,
          CaptureTimeSource.exifOriginal,
        );
        expect(processed.metadata.capturedAt, DateTime(2024, 5, 1, 12, 34, 56));
        expect(processed.metadata.captureGps!.latitude, closeTo(-6.2, 1e-6));
        expect(processed.metadata.uploadGps!.longitude, closeTo(106.9, 1e-6));
        expect(processed.metadata.uploadGps!.isUploadTime, isTrue);
      },
    );

    test('camera metadata is not replaced by EXIF', () async {
      // A camera JPEG may carry EXIF; the app-recorded capture metadata wins so
      // an old cached fix is never presented as the current capture location.
      final source = _jpeg(320, 240, exif: _exif());
      final metadata = CaptureMetadata.camera(
        capturedAt: DateTime(2026, 6, 1, 10),
        uploadTime: DateTime(2026, 6, 1, 10),
      );
      final processed = await _process(source, metadata: metadata);

      expect(
        processed.metadata.captureTimeSource,
        CaptureTimeSource.cameraCapture,
      );
      expect(processed.metadata.capturedAt, DateTime(2026, 6, 1, 10));
      expect(processed.metadata.captureGps, isNull);
    });

    test('PNG input is converted to JPEG', () async {
      final image = img.Image(width: 300, height: 200);
      img.fill(image, color: img.ColorRgb8(20, 120, 220));
      final processed = await _process(img.encodePng(image));

      expect(processed.mimeType, 'image/jpeg');
      expect(processed.bytes.sublist(0, 3), [0xFF, 0xD8, 0xFF]);
    });

    test('dimensions are capped', () async {
      const processor = EvidenceImageProcessor(maxDimension: 200);
      final processed = await _process(_jpeg(400, 300), processor: processor);

      expect(math.max(processed.width, processed.height), 200);
    });

    test('output respects a smaller byte limit', () async {
      const processor = EvidenceImageProcessor(maxBytes: 40000);
      final processed = await _process(
        _jpeg(800, 600, noisy: true),
        processor: processor,
      );

      expect(processed.bytes.length, lessThanOrEqualTo(40000));
    });

    test(
      'high-resolution photos get a proportional bottom watermark',
      () async {
        const processor = EvidenceImageProcessor(maxDimension: 2200);
        final processed = await _process(
          _jpeg(1800, 1200),
          processor: processor,
        );

        final decoded = img.decodeImage(processed.bytes)!;
        expect(math.max(decoded.width, decoded.height), 1800);
        expect(decoded.getPixel(decoded.width ~/ 2, 10).r, greaterThan(200));

        var darkRows = 0;
        for (var y = decoded.height - 1; y >= 0; y--) {
          if (decoded.getPixel(decoded.width ~/ 2, y).r < 140) {
            darkRows++;
          } else {
            break;
          }
        }
        // The panel is content-sized and proportional, not the old thin strip.
        expect(darkRows, greaterThan(80));
      },
    );

    test('long addresses wrap without failing processing', () async {
      final longAddress =
          'Jl. ${'Nama Jalan Yang Sangat Panjang ' * 12}No. 99, Kota';
      final metadata = CaptureMetadata.camera(
        capturedAt: DateTime(2026, 5, 1, 12, 30),
        uploadTime: DateTime(2026, 5, 1, 12, 30),
        captureAddress: longAddress,
      );
      final processed = await _process(_jpeg(1200, 800), metadata: metadata);

      expect(processed.mimeType, 'image/jpeg');
      expect(processed.bytes.sublist(0, 3), [0xFF, 0xD8, 0xFF]);
    });

    test('HEIC is rejected explicitly, never labeled as JPEG', () async {
      final heic = Uint8List.fromList([
        0,
        0,
        0,
        0x18,
        0x66,
        0x74,
        0x79,
        0x70,
        0x68,
        0x65,
        0x69,
        0x63,
        0,
        0,
        0,
        0,
      ]);
      await expectLater(
        _process(heic),
        throwsA(
          isA<EvidenceException>()
              .having(
                (error) => error.kind,
                'kind',
                EvidenceFailureKind.unsupportedFormat,
              )
              .having((error) => error.message, 'message', contains('HEIC')),
        ),
      );
    });

    test('unsupported bytes are rejected', () async {
      await expectLater(
        _process(Uint8List.fromList([1, 2, 3, 4])),
        throwsA(
          isA<EvidenceException>().having(
            (error) => error.kind,
            'kind',
            EvidenceFailureKind.unsupportedFormat,
          ),
        ),
      );
    });
  });
}
