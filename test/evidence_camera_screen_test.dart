import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image/image.dart' as img;

import 'package:dispatch_tracking/core/constants/enums.dart';
import 'package:dispatch_tracking/features/evidence/data/reverse_geocoder.dart';
import 'package:dispatch_tracking/features/evidence/domain/evidence_models.dart';
import 'package:dispatch_tracking/features/evidence/domain/evidence_watermark.dart';
import 'package:dispatch_tracking/features/evidence/presentation/evidence_camera_adapter.dart';
import 'package:dispatch_tracking/features/evidence/presentation/evidence_camera_screen.dart';

final Uint8List _tinyPng = img.encodePng(img.Image(width: 2, height: 2));

class _FakeAdapter implements EvidenceCameraAdapter {
  bool initialized = false;
  bool disposed = false;
  int pictureCalls = 0;

  @override
  Future<void> initialize() async {
    initialized = true;
  }

  @override
  Widget buildPreview() => const ColoredBox(color: Color(0xFF101010));

  @override
  Future<Uint8List> takePicture() async {
    pictureCalls++;
    return _tinyPng;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }

  @override
  bool get isInitialized => initialized;
}

class _FakeReverseGeocoder implements ReverseGeocoder {
  _FakeReverseGeocoder({this.gate});

  final Completer<String?>? gate;
  int calls = 0;

  @override
  Future<String?> reverse(double latitude, double longitude) async {
    calls++;
    if (gate != null) return gate!.future;
    return 'Jl. Test No. 1, Jakarta';
  }
}

class _TestClock {
  _TestClock([DateTime? value]) : now = value ?? DateTime(2026, 1, 1, 10);

  DateTime now;

  DateTime call() => now;
}

Position _position({
  double latitude = -6.2,
  double longitude = 106.8,
  double accuracy = 5,
  DateTime? timestamp,
}) {
  return Position(
    latitude: latitude,
    longitude: longitude,
    timestamp: timestamp ?? DateTime(2026, 1, 1, 10),
    accuracy: accuracy,
    altitude: 0,
    altitudeAccuracy: 0,
    heading: 0,
    headingAccuracy: 0,
    speed: 0,
    speedAccuracy: 0,
  );
}

class _Harness extends StatefulWidget {
  const _Harness({required this.screenBuilder});

  final Widget Function() screenBuilder;

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  CameraCaptureResult? result;
  bool returned = false;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () async {
                final result = await Navigator.of(context)
                    .push<CameraCaptureResult>(
                      MaterialPageRoute<CameraCaptureResult>(
                        builder: (_) => widget.screenBuilder(),
                      ),
                    );
                if (!mounted) return;
                setState(() {
                  this.result = result;
                  returned = true;
                });
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
  }
}

Future<_HarnessState> _openCamera(
  WidgetTester tester, {
  required _FakeAdapter adapter,
  required _TestClock clock,
  ValueNotifier<Position?>? position,
  Future<GpsFix?> Function()? oneShotFix,
  ReverseGeocodeCache? reverseGeocoder,
  Object? factoryError,
  double targetAccuracyMeters = 10,
  Duration refinementTimeout = const Duration(seconds: 4),
}) async {
  final owned = position == null;
  final notifier =
      position ?? ValueNotifier<Position?>(_position(timestamp: clock.now));
  if (owned) addTearDown(notifier.dispose);

  await tester.pumpWidget(
    _Harness(
      screenBuilder: () => EvidenceCameraScreen(
        taskId: 'task-1',
        evidenceType: EvidenceType.PICKUP,
        driverId: 'driver-1',
        driverName: 'Budi',
        latestPosition: notifier,
        oneShotFix: oneShotFix ?? () async => null,
        reverseGeocoder:
            reverseGeocoder ??
            ReverseGeocodeCache(
              geocoder: _FakeReverseGeocoder(),
              clock: clock.call,
            ),
        clock: clock.call,
        targetAccuracyMeters: targetAccuracyMeters,
        refinementTimeout: refinementTimeout,
        cameraFactory: () async {
          if (factoryError != null) throw factoryError;
          await adapter.initialize();
          return adapter;
        },
        openSettings: () async {},
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
  await tester.pump();
  return tester.state<_HarnessState>(find.byType(_Harness));
}

void main() {
  testWidgets('live overlay shows task, driver, GPS, accuracy and address', (
    tester,
  ) async {
    final clock = _TestClock();
    await _openCamera(tester, adapter: _FakeAdapter(), clock: clock);

    expect(find.textContaining('BUKTI PENGAMBILAN - KAMERA'), findsOneWidget);
    expect(find.textContaining('Task: task-1'), findsOneWidget);
    expect(find.textContaining('Driver: Budi'), findsOneWidget);
    expect(
      find.textContaining('GPS capture: -6.200000, 106.800000'),
      findsOneWidget,
    );
    expect(find.textContaining('akurasi perkiraan 5 m'), findsOneWidget);
    expect(find.textContaining('Alamat: Jl. Test No. 1'), findsOneWidget);
  });

  testWidgets('timestamp updates visibly while the camera is open', (
    tester,
  ) async {
    final clock = _TestClock(DateTime(2026, 1, 1, 10));
    await _openCamera(tester, adapter: _FakeAdapter(), clock: clock);

    expect(
      find.textContaining('Waktu capture: 2026-01-01 10:00:00'),
      findsOneWidget,
    );

    clock.now = DateTime(2026, 1, 1, 10, 0, 1);
    await tester.pump(const Duration(seconds: 1));

    expect(
      find.textContaining('Waktu capture: 2026-01-01 10:00:01'),
      findsOneWidget,
    );
  });

  testWidgets('capture freezes metadata; retake and confirm return it', (
    tester,
  ) async {
    final clock = _TestClock();
    final adapter = _FakeAdapter();
    final geocoder = _FakeReverseGeocoder();
    final notifier = ValueNotifier<Position?>(_position(timestamp: clock.now));
    addTearDown(notifier.dispose);
    final state = await _openCamera(
      tester,
      adapter: adapter,
      clock: clock,
      position: notifier,
      reverseGeocoder: ReverseGeocodeCache(
        geocoder: geocoder,
        clock: clock.call,
      ),
    );

    await tester.tap(find.byIcon(Icons.camera));
    await tester.pump();
    await tester.pump();

    expect(find.text('Gunakan Foto'), findsOneWidget);
    expect(
      find.textContaining('Waktu capture: 2026-01-01 10:00:00'),
      findsOneWidget,
    );

    // The frozen snapshot must not follow a later clock/GPS change.
    clock.now = DateTime(2026, 1, 1, 10, 30);
    notifier.value = _position(timestamp: clock.now);
    await tester.pump(const Duration(seconds: 1));
    expect(
      find.textContaining('Waktu capture: 2026-01-01 10:00:00'),
      findsOneWidget,
    );

    await tester.tap(find.text('Ambil Ulang'));
    await tester.pump();
    expect(find.text('Gunakan Foto'), findsNothing);
    expect(find.byIcon(Icons.camera), findsOneWidget);

    await tester.tap(find.byIcon(Icons.camera));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('Gunakan Foto'));
    await tester.pump();
    await tester.pump();

    expect(adapter.pictureCalls, 2);
    expect(state.returned, isTrue);
    final result = state.result;
    expect(result, isNotNull);
    // The second capture happened after the clock advanced to 10:30; the
    // frozen confirmation above proved the first snapshot stayed at 10:00.
    expect(result!.metadata.capturedAt, DateTime(2026, 1, 1, 10, 30));
    expect(result.metadata.captureGps!.latitude, -6.2);
    expect(result.metadata.captureAddress, 'Jl. Test No. 1, Jakarta');
    expect(result.metadata.captureTimeSource, CaptureTimeSource.cameraCapture);
    expect(result.metadata.accuracyTargetMeters, 10);

    // The baked watermark input is the frozen snapshot, so the pixels carry
    // the same address/time/GPS that the overlay showed.
    final lines = buildWatermarkLines(
      metadata: result.metadata,
      source: EvidenceSource.camera,
      evidenceType: EvidenceType.PICKUP,
      taskId: 'task-1',
      driverName: 'Budi',
      uploadTime: result.metadata.uploadTime,
    );
    expect(lines, contains('Alamat: Jl. Test No. 1, Jakarta'));
    expect(
      lines.any((line) => line.contains('Waktu capture: 2026-01-01 10:30:00')),
      isTrue,
    );
    expect(
      lines.any((line) => line.contains('GPS capture: -6.200000')),
      isTrue,
    );
  });

  testWidgets('permission denial shows retry and settings', (tester) async {
    final clock = _TestClock();
    await _openCamera(
      tester,
      adapter: _FakeAdapter(),
      clock: clock,
      factoryError: const CameraStartupException(
        CameraStartupFailure.permissionDenied,
        'Izin kamera ditolak. Aktifkan izin kamera dari pengaturan aplikasi.',
      ),
    );

    expect(find.textContaining('Izin kamera ditolak'), findsOneWidget);
    expect(find.text('Coba Lagi'), findsOneWidget);
    expect(find.text('Buka Pengaturan'), findsOneWidget);
  });

  testWidgets('unavailable camera shows a controlled error', (tester) async {
    final clock = _TestClock();
    await _openCamera(
      tester,
      adapter: _FakeAdapter(),
      clock: clock,
      factoryError: const CameraStartupException(
        CameraStartupFailure.unavailable,
        'Kamera tidak tersedia pada perangkat ini.',
      ),
    );

    expect(find.textContaining('Kamera tidak tersedia'), findsOneWidget);
    expect(find.text('Buka Pengaturan'), findsNothing);
  });

  testWidgets('initialization failure is caught', (tester) async {
    final clock = _TestClock();
    await _openCamera(
      tester,
      adapter: _FakeAdapter(),
      clock: clock,
      factoryError: StateError('boom'),
    );

    expect(find.textContaining('Kamera gagal dimulai'), findsOneWidget);
  });

  testWidgets('GPS unavailable waits for signal and freezes unavailable', (
    tester,
  ) async {
    final clock = _TestClock();
    final notifier = ValueNotifier<Position?>(null);
    addTearDown(notifier.dispose);
    await _openCamera(
      tester,
      adapter: _FakeAdapter(),
      clock: clock,
      position: notifier,
      oneShotFix: () async => null,
    );
    await tester.pump(const Duration(seconds: 1));

    expect(find.textContaining('GPS capture: menunggu sinyal'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.camera));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();

    expect(find.textContaining('GPS capture: tidak tersedia'), findsOneWidget);
    expect(find.textContaining('Alamat: tidak tersedia'), findsOneWidget);
  });

  testWidgets('address loading is shown, then replaced by the result', (
    tester,
  ) async {
    final clock = _TestClock();
    final gate = Completer<String?>();
    final geocoder = _FakeReverseGeocoder(gate: gate);
    await _openCamera(
      tester,
      adapter: _FakeAdapter(),
      clock: clock,
      reverseGeocoder: ReverseGeocodeCache(
        geocoder: geocoder,
        clock: clock.call,
      ),
    );

    expect(find.textContaining('Alamat: memuat...'), findsOneWidget);

    gate.complete('Jl. Selesai No. 2');
    await tester.pump();
    await tester.pump();

    expect(find.textContaining('Alamat: Jl. Selesai No. 2'), findsOneWidget);
  });

  testWidgets('low accuracy is surfaced honestly', (tester) async {
    final clock = _TestClock();
    final notifier = ValueNotifier<Position?>(
      _position(accuracy: 120, timestamp: clock.now),
    );
    addTearDown(notifier.dispose);
    await _openCamera(
      tester,
      adapter: _FakeAdapter(),
      clock: clock,
      position: notifier,
      oneShotFix: () async => null,
    );

    expect(find.textContaining('akurasi perkiraan 120 m'), findsOneWidget);
  });

  testWidgets('a new position updates the live GPS overlay', (tester) async {
    final clock = _TestClock();
    final notifier = ValueNotifier<Position?>(_position(timestamp: clock.now));
    addTearDown(notifier.dispose);
    await _openCamera(
      tester,
      adapter: _FakeAdapter(),
      clock: clock,
      position: notifier,
    );

    expect(
      find.textContaining('GPS capture: -6.200000, 106.800000'),
      findsOneWidget,
    );

    notifier.value = _position(
      latitude: -6.3,
      longitude: 106.9,
      accuracy: 8,
      timestamp: clock.now,
    );
    await tester.pump();
    await tester.pump();

    expect(
      find.textContaining('GPS capture: -6.300000, 106.900000'),
      findsOneWidget,
    );
    expect(find.textContaining('akurasi perkiraan 8 m'), findsOneWidget);
  });

  testWidgets('a stale fix is not presented as current', (tester) async {
    final clock = _TestClock();
    final notifier = ValueNotifier<Position?>(
      _position(timestamp: clock.now.subtract(const Duration(minutes: 5))),
    );
    addTearDown(notifier.dispose);
    await _openCamera(
      tester,
      adapter: _FakeAdapter(),
      clock: clock,
      position: notifier,
      oneShotFix: () async => null,
    );
    await tester.pump(const Duration(seconds: 1));

    expect(find.textContaining('GPS capture: menunggu sinyal'), findsOneWidget);
    expect(find.textContaining('-6.200000'), findsNothing);

    await tester.tap(find.byIcon(Icons.camera));
    await tester.pump();
    await tester.pump();

    expect(find.textContaining('GPS capture: tidak tersedia'), findsOneWidget);
  });

  testWidgets('capturing while the address loads freezes it unavailable', (
    tester,
  ) async {
    final clock = _TestClock();
    final gate = Completer<String?>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete(null);
    });
    await _openCamera(
      tester,
      adapter: _FakeAdapter(),
      clock: clock,
      reverseGeocoder: ReverseGeocodeCache(
        geocoder: _FakeReverseGeocoder(gate: gate),
        clock: clock.call,
      ),
    );

    expect(find.textContaining('Alamat: memuat...'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.camera));
    await tester.pump();
    await tester.pump();

    // The documented policy: a still-loading address is recorded as
    // unavailable, never replaced with a different address or invented.
    expect(find.textContaining('Alamat: tidak tersedia'), findsOneWidget);
  });

  testWidgets('an accurate fresh fix does not trigger refinement', (
    tester,
  ) async {
    final clock = _TestClock();
    var calls = 0;
    final notifier = ValueNotifier<Position?>(
      _position(accuracy: 5, timestamp: clock.now),
    );
    addTearDown(notifier.dispose);
    await _openCamera(
      tester,
      adapter: _FakeAdapter(),
      clock: clock,
      position: notifier,
      oneShotFix: () async {
        calls++;
        return null;
      },
    );

    expect(calls, 0);
    await tester.tap(find.byIcon(Icons.camera));
    await tester.pump();
    await tester.pump();

    expect(calls, 0);
    expect(find.textContaining('akurasi perkiraan 5 m'), findsOneWidget);
    expect(find.textContaining('presisi terbatas'), findsNothing);
  });

  testWidgets(
    'shutter reuses a running refinement and prefers the better fix',
    (tester) async {
      final clock = _TestClock();
      final gate = Completer<GpsFix?>();
      var calls = 0;
      final notifier = ValueNotifier<Position?>(
        _position(accuracy: 25, timestamp: clock.now),
      );
      addTearDown(notifier.dispose);
      addTearDown(() {
        if (!gate.isCompleted) gate.complete(null);
      });
      final state = await _openCamera(
        tester,
        adapter: _FakeAdapter(),
        clock: clock,
        position: notifier,
        oneShotFix: () {
          calls++;
          return gate.future;
        },
      );

      expect(calls, 1, reason: 'background refinement already started');
      await tester.tap(find.byIcon(Icons.camera));
      await tester.pump();
      expect(calls, 1, reason: 'shutter must reuse the in-flight one-shot');

      gate.complete(
        GpsFix(
          latitude: -6.2,
          longitude: 106.8,
          accuracyMeters: 7,
          timestamp: clock.now,
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(find.textContaining('akurasi perkiraan 7 m'), findsOneWidget);
      await tester.tap(find.text('Gunakan Foto'));
      await tester.pump();
      await tester.pump();

      final result = state.result;
      expect(result, isNotNull);
      expect(result!.metadata.captureGps!.accuracyMeters, 7);
      expect(result.metadata.accuracyTargetMeters, 10);
    },
  );

  testWidgets('refinement timeout keeps the actual fix and discloses limits', (
    tester,
  ) async {
    final clock = _TestClock();
    final gate = Completer<GpsFix?>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete(null);
    });
    final notifier = ValueNotifier<Position?>(
      _position(accuracy: 25, timestamp: clock.now),
    );
    addTearDown(notifier.dispose);
    await _openCamera(
      tester,
      adapter: _FakeAdapter(),
      clock: clock,
      position: notifier,
      refinementTimeout: const Duration(seconds: 1),
      oneShotFix: () => gate.future,
    );

    await tester.tap(find.byIcon(Icons.camera));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();

    expect(find.textContaining('akurasi perkiraan 25 m'), findsOneWidget);
    expect(find.textContaining('presisi terbatas'), findsOneWidget);

    gate.complete(null);
    await tester.pump();
  });

  testWidgets(
    'a fresh coarse fused fix does not replace a better accurate fix',
    (tester) async {
      final clock = _TestClock(DateTime(2026, 1, 1, 10));
      var oneShotCalls = 0;
      final notifier = ValueNotifier<Position?>(
        _position(
          accuracy: 5,
          timestamp: clock.now.subtract(const Duration(seconds: 13)),
        ),
      );
      addTearDown(notifier.dispose);
      final state = await _openCamera(
        tester,
        adapter: _FakeAdapter(),
        clock: clock,
        position: notifier,
        oneShotFix: () {
          oneShotCalls++;
          return Future<GpsFix?>.value(
            GpsFix(
              latitude: -6.3,
              longitude: 106.9,
              accuracyMeters: 56,
              timestamp: clock.now,
            ),
          );
        },
      );
      await tester.pump();

      expect(oneShotCalls, greaterThan(0));
      expect(find.textContaining('akurasi perkiraan 5 m'), findsOneWidget);
      expect(find.textContaining('akurasi perkiraan 56 m'), findsNothing);

      await tester.tap(find.byIcon(Icons.camera));
      await tester.pump();
      await tester.pump();
      await tester.tap(find.text('Gunakan Foto'));
      await tester.pump();
      await tester.pump();

      expect(state.result, isNotNull);
      expect(state.result!.metadata.captureGps!.accuracyMeters, 5);
      expect(state.result!.metadata.captureGps!.latitude, -6.2);
    },
  );

  testWidgets('capture timestamp is frozen after refinement completes', (
    tester,
  ) async {
    final clock = _TestClock(DateTime(2026, 1, 1, 10));
    final gate = Completer<GpsFix?>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete(null);
    });
    final notifier = ValueNotifier<Position?>(
      _position(accuracy: 25, timestamp: clock.now),
    );
    addTearDown(notifier.dispose);
    final state = await _openCamera(
      tester,
      adapter: _FakeAdapter(),
      clock: clock,
      position: notifier,
      oneShotFix: () => gate.future,
    );

    await tester.tap(find.byIcon(Icons.camera));
    await tester.pump();

    clock.now = clock.now.add(const Duration(seconds: 3));
    gate.complete(
      GpsFix(
        latitude: -6.2,
        longitude: 106.8,
        accuracyMeters: 7,
        timestamp: clock.now,
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('Gunakan Foto'), findsOneWidget);
    await tester.tap(find.text('Gunakan Foto'));
    await tester.pump();
    await tester.pump();

    expect(state.result, isNotNull);
    expect(state.result!.metadata.capturedAt, DateTime(2026, 1, 1, 10, 0, 3));
    expect(state.result!.metadata.captureGps!.accuracyMeters, 7);
    expect(
      state.result!.metadata.captureGps!.timestamp,
      DateTime(2026, 1, 1, 10, 0, 3),
    );
  });

  testWidgets('adapter is disposed when the screen is popped', (tester) async {
    final adapter = _FakeAdapter();
    final clock = _TestClock();
    await _openCamera(tester, adapter: adapter, clock: clock);
    expect(adapter.initialized, isTrue);
    expect(find.byIcon(Icons.camera), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();

    expect(find.byType(EvidenceCameraScreen), findsNothing);
    expect(adapter.disposed, isTrue);
  });
}
