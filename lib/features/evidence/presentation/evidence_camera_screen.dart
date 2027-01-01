import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import 'package:dispatch_tracking/core/constants/enums.dart';
import 'package:dispatch_tracking/features/evidence/data/accurate_location_channel.dart';
import 'package:dispatch_tracking/features/evidence/data/evidence_location_provider.dart';
import 'package:dispatch_tracking/features/evidence/data/reverse_geocoder.dart';
import 'package:dispatch_tracking/features/evidence/domain/evidence_models.dart';
import 'package:dispatch_tracking/features/evidence/domain/evidence_watermark.dart';
import 'package:dispatch_tracking/features/evidence/presentation/evidence_camera_adapter.dart';
import 'package:dispatch_tracking/app/theme/app_theme.dart';

/// Frozen result returned by the in-app camera.
///
/// [metadata] is the exact snapshot displayed in the overlay at shutter time;
/// the queue/processor bake the same values into the final pixels.
class CameraCaptureResult {
  final Uint8List bytes;
  final CaptureMetadata metadata;

  const CameraCaptureResult({required this.bytes, required this.metadata});
}

/// In-app camera with a live GPS/time/address overlay.
///
/// Uses the `camera` plugin's preview (not the system camera app) and freezes
/// one metadata snapshot on shutter. It never opens a second GPS stream: the
/// live overlay reads the existing Phase 3.1 publisher's [latestPosition].
class EvidenceCameraScreen extends StatefulWidget {
  const EvidenceCameraScreen({
    super.key,
    required this.taskId,
    required this.evidenceType,
    required this.driverId,
    required this.driverName,
    required this.latestPosition,
    this.oneShotFix,
    this.reverseGeocoder,
    this.clock,
    this.cameraFactory,
    this.openSettings,
    this.freshness = const Duration(seconds: 30),
    this.maxFixAge = const Duration(seconds: 12),
    this.targetAccuracyMeters = 10,
    this.refinementTimeout = const Duration(seconds: 4),
  });

  final String taskId;
  final EvidenceType evidenceType;
  final String driverId;
  final String driverName;

  /// Latest fix from the existing continuous publisher.
  final ValueListenable<Position?> latestPosition;

  /// Carefully managed one-shot fallback when the publisher has no fresh fix.
  final Future<GpsFix?> Function()? oneShotFix;

  /// Injected address cache for tests; production uses Geoapify.
  final ReverseGeocodeCache? reverseGeocoder;

  final DateTime Function()? clock;
  final EvidenceCameraAdapterFactory? cameraFactory;
  final Future<void> Function()? openSettings;

  /// A fix older than this is not presented as current.
  final Duration freshness;

  /// Preferred maximum age of the fix at shutter time. An older fix triggers
  /// refinement even when its accuracy is acceptable, because the timestamp
  /// stamped on evidence should describe the capture moment.
  final Duration maxFixAge;

  /// Preferred accuracy. A worse fix is still shown with an honest
  /// "presisi terbatas" disclosure; it is never replaced by fake coordinates.
  final double targetAccuracyMeters;

  /// Maximum time the shutter will wait for a one-shot accuracy refinement.
  final Duration refinementTimeout;

  @override
  State<EvidenceCameraScreen> createState() => _EvidenceCameraScreenState();
}

class _EvidenceCameraScreenState extends State<EvidenceCameraScreen>
    with WidgetsBindingObserver {
  EvidenceCameraAdapter? _adapter;
  CameraStartupException? _cameraError;
  bool _initializing = true;
  bool _capturing = false;
  String? _captureError;

  late final ReverseGeocodeCache _addressCache;
  DateTime _now = DateTime.now();
  Timer? _ticker;

  Position? _position;
  GpsFix? _oneShotFixValue;
  Future<GpsFix?>? _oneShotFuture;
  DateTime? _lastOneShotAt;

  Uint8List? _capturedBytes;
  CaptureMetadata? _snapshot;

  int _cameraGeneration = 0;

  DateTime Function() get _clock => widget.clock ?? DateTime.now;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _now = _clock();
    _addressCache =
        widget.reverseGeocoder ??
        ReverseGeocodeCache(geocoder: GeoapifyReverseGeocoder(), clock: _clock);
    _position = _nonMock(widget.latestPosition.value);
    widget.latestPosition.addListener(_onPositionChanged);

    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _now = _clock());
      _maybeGeocode();
      _maybeAcquireOneShot();
    });

    unawaited(_initCamera());
    _maybeAcquireOneShot();
    _maybeGeocode();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    widget.latestPosition.removeListener(_onPositionChanged);
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_disposeCamera());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      unawaited(_disposeCamera());
      if (mounted) setState(() {});
      return;
    }
    if (state == AppLifecycleState.resumed &&
        _capturedBytes == null &&
        _adapter == null) {
      unawaited(_initCamera());
    }
  }

  Future<void> _initCamera() async {
    final generation = ++_cameraGeneration;
    if (mounted) {
      setState(() {
        _initializing = true;
        _cameraError = null;
      });
    }
    try {
      final factory = widget.cameraFactory ?? createPluginCameraAdapter;
      final adapter = await factory();
      if (!mounted || generation != _cameraGeneration) {
        await adapter.dispose();
        return;
      }
      setState(() {
        _adapter = adapter;
        _initializing = false;
      });
    } on CameraStartupException catch (error) {
      if (!mounted || generation != _cameraGeneration) return;
      setState(() {
        _cameraError = error;
        _initializing = false;
      });
    } catch (_) {
      if (!mounted || generation != _cameraGeneration) return;
      setState(() {
        _cameraError = const CameraStartupException(
          CameraStartupFailure.initialization,
          'Kamera gagal dimulai. Coba lagi.',
        );
        _initializing = false;
      });
    }
  }

  Future<void> _disposeCamera() async {
    final adapter = _adapter;
    _adapter = null;
    if (adapter != null) await adapter.dispose();
  }

  void _onPositionChanged() {
    if (!mounted) return;
    setState(() => _position = _nonMock(widget.latestPosition.value));
    _maybeGeocode();
  }

  Position? _nonMock(Position? position) {
    return position == null || position.isMocked ? null : position;
  }

  /// Returns the most accurate fresh fix, not merely the newest one.
  ///
  /// A fused provider can deliver a fresh coarse Wi-Fi/cell fix seconds after
  /// a good GNSS fix. Choosing solely by timestamp would replace e.g. a 5 m
  /// fix with a 56 m fix. Ties are broken by the newer timestamp.
  GpsFix? _freshFix() {
    final now = _clock();
    GpsFix? best;
    for (final fix in <GpsFix?>[
      _position == null ? null : _toFix(_position!),
      _oneShotFixValue,
    ]) {
      if (!_isUsableFix(fix, now)) continue;
      if (best == null) {
        best = fix;
        continue;
      }
      final accuracy = fix!.accuracyMeters ?? double.infinity;
      final bestAccuracy = best.accuracyMeters ?? double.infinity;
      final isMoreAccurate = accuracy < bestAccuracy;
      final isSameAccuracyAndNewer =
          accuracy == bestAccuracy &&
          fix.timestamp!.isAfter(best.timestamp!);
      if (isMoreAccurate || isSameAccuracyAndNewer) {
        best = fix;
      }
    }
    return best;
  }

  bool _isUsableFix(GpsFix? fix, DateTime now) {
    if (fix == null || !fix.isValid) return false;
    final timestamp = fix.timestamp;
    if (timestamp == null) return false;
    return now.difference(timestamp) <= widget.freshness;
  }

  GpsFix _toFix(Position position) {
    return GpsFix(
      latitude: position.latitude,
      longitude: position.longitude,
      accuracyMeters: position.accuracy > 0 ? position.accuracy : null,
      timestamp: position.timestamp,
      isUploadTime: false,
    );
  }

  bool _needsRefinement(GpsFix? fix) {
    if (fix == null) return true;
    final accuracy = fix.accuracyMeters;
    if (accuracy == null || accuracy > widget.targetAccuracyMeters) {
      return true;
    }
    final timestamp = fix.timestamp;
    if (timestamp == null) return true;
    return _clock().difference(timestamp) > widget.maxFixAge;
  }

  /// Reuses an in-flight one-shot instead of starting a second one when the
  /// shutter is pressed while a background refinement is already running.
  Future<GpsFix?> _requestOneShot(Duration timeout) {
    final existing = _oneShotFuture;
    if (existing != null) return existing;

    final oneShot = widget.oneShotFix ?? () async {
      // Android: wait for a fresh fused fix that meets the accuracy target.
      // Leave a small margin so the native best-effort result can arrive
      // before the Dart-side timeout fires.
      final nativeWait = timeout > const Duration(milliseconds: 500)
          ? timeout - const Duration(milliseconds: 250)
          : timeout;
      final native = await AccurateLocationChannel.currentFix(
        targetAccuracyMeters: widget.targetAccuracyMeters,
        maxWait: nativeWait,
      );
      if (native != null) return native;
      return const GeolocatorEvidenceLocationProvider().currentFix();
    };
    final future = oneShot()
        .timeout(timeout, onTimeout: () => null)
        .catchError((_) => null);
    _oneShotFuture = future;
    unawaited(
      future.whenComplete(() {
        if (identical(_oneShotFuture, future)) _oneShotFuture = null;
      }),
    );
    return future;
  }

  void _maybeAcquireOneShot() {
    if (!mounted || _capturedBytes != null) return;
    final current = _freshFix();
    if (current != null && !_needsRefinement(current)) return;
    if (_oneShotFuture != null) return;
    final now = _clock();
    final last = _lastOneShotAt;
    if (last != null && now.difference(last) < const Duration(seconds: 10)) {
      return;
    }
    _lastOneShotAt = now;
    unawaited(
      _requestOneShot(const Duration(seconds: 9)).then((fix) {
        if (!mounted) return;
        setState(() => _oneShotFixValue = fix);
      }),
    );
  }

  void _maybeGeocode() {
    if (!mounted || _capturedBytes != null) return;
    final fix = _freshFix();
    if (fix == null) return;
    if (!_addressCache.shouldRefresh(fix.latitude, fix.longitude)) return;
    unawaited(
      _addressCache
          .resolve(latitude: fix.latitude, longitude: fix.longitude)
          .then((_) {
            if (mounted) setState(() {});
          }),
    );
  }

  CaptureMetadata _liveMetadata() {
    final fix = _freshFix();
    return CaptureMetadata.camera(
      capturedAt: _now,
      uploadTime: _now,
      captureGps: fix,
      captureAddress: fix == null
          ? null
          : _addressCache.addressFor(fix.latitude, fix.longitude),
      accuracyTargetMeters: widget.targetAccuracyMeters,
    );
  }

  Future<void> _capture() async {
    final adapter = _adapter;
    if (adapter == null || _capturing || _capturedBytes != null) return;

    setState(() {
      _capturing = true;
      _captureError = null;
    });

    var fix = _freshFix();
    if (_needsRefinement(fix)) {
      try {
        final fallback = await _requestOneShot(widget.refinementTimeout)
            .timeout(widget.refinementTimeout, onTimeout: () => null);
        final now = _clock();
        if (_isUsableFix(fallback, now)) {
          final fallbackAccuracy = fallback!.accuracyMeters ?? double.infinity;
          final currentAccuracy = fix?.accuracyMeters ?? double.infinity;
          if (fix == null || fallbackAccuracy < currentAccuracy) {
            fix = fallback;
          }
        }
      } catch (_) {
        // Keep the fresh fix (possibly low accuracy) rather than inventing one.
      }
    }

    // Freeze the timestamp at the actual shutter, after any refinement wait,
    // so the stamped capture time is not earlier than the wait that produced
    // the GPS fix.
    final capturedAt = _clock();

    // Freeze exactly what the overlay shows: one timestamp, one fix, and an
    // address only when it belongs to that fix. Loading/unavailable stays
    // unavailable; it is never invented.
    final metadata = CaptureMetadata.camera(
      capturedAt: capturedAt,
      uploadTime: capturedAt,
      captureGps: fix,
      captureAddress: fix == null
          ? null
          : _addressCache.addressFor(fix.latitude, fix.longitude),
      accuracyTargetMeters: widget.targetAccuracyMeters,
    );

    try {
      final bytes = await adapter.takePicture();
      if (!mounted) return;
      setState(() {
        _capturedBytes = bytes;
        _snapshot = metadata;
        _capturing = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _capturing = false;
        _captureError = 'Gagal mengambil foto. Coba lagi.';
      });
    }
  }

  void _retake() {
    setState(() {
      _capturedBytes = null;
      _snapshot = null;
      _captureError = null;
    });
    if (_adapter == null) unawaited(_initCamera());
  }

  void _confirm() {
    final bytes = _capturedBytes;
    final snapshot = _snapshot;
    if (bytes == null || snapshot == null) return;
    Navigator.of(context)
        .pop(CameraCaptureResult(bytes: bytes, metadata: snapshot));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text('Bukti ${widget.evidenceType.displayName}'),
        actions: [
          IconButton(
            tooltip: 'Tutup',
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_capturedBytes != null && _snapshot != null) {
      return _buildConfirmation();
    }
    if (_cameraError != null) return _buildCameraError(_cameraError!);
    if (_initializing || _adapter == null) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: Colors.white),
            SizedBox(height: 12),
            Text(
              'Menyiapkan kamera...',
              style: TextStyle(color: Colors.white70),
            ),
          ],
        ),
      );
    }
    return _buildLive();
  }

  Widget _buildLive() {
    final metadata = _liveMetadata();
    final lines = _overlayLines(metadata, frozen: false);
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(child: _adapter!.buildPreview()),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: _buildOverlayCard(
            lines: lines,
            frozen: false,
            actions: [
              _CaptureButton(
                busy: _capturing,
                onPressed: _capturing ? null : _capture,
              ),
            ],
          ),
        ),
        if (_captureError != null)
          Positioned(
            left: 12,
            right: 12,
            bottom: 210,
            child: _ErrorBanner(message: _captureError!),
          ),
      ],
    );
  }

  Widget _buildConfirmation() {
    final snapshot = _snapshot!;
    final lines = _overlayLines(snapshot, frozen: true);
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: Image.memory(
            _capturedBytes!,
            fit: BoxFit.contain,
            gaplessPlayback: true,
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: _buildOverlayCard(
            lines: lines,
            frozen: true,
            actions: [
              OutlinedButton(
                onPressed: _retake,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Colors.white70),
                ),
                child: const Text('Ambil Ulang'),
              ),
              const SizedBox(width: 12),
              ElevatedButton(
                onPressed: _confirm,
                child: const Text('Gunakan Foto'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  List<String> _overlayLines(CaptureMetadata metadata, {required bool frozen}) {
    final lines = buildWatermarkLines(
      metadata: metadata,
      source: EvidenceSource.camera,
      evidenceType: widget.evidenceType,
      taskId: widget.taskId,
      driverName: widget.driverName,
      uploadTime: metadata.uploadTime,
    );

    if (frozen) return lines;

    // Live-only states: clearly show loading/unavailable without pretending a
    // value exists. The frozen snapshot uses the honest "tidak tersedia".
    final addressIndex = lines.indexWhere((line) => line.startsWith('Alamat:'));
    if (addressIndex >= 0 &&
        metadata.captureAddress == null &&
        _addressCache.isLoading) {
      lines[addressIndex] = 'Alamat: memuat...';
    }
    final gpsIndex = lines.indexWhere(
      (line) => line.startsWith('Lokasi GPS:'),
    );
    if (gpsIndex >= 0 && metadata.captureGps == null) {
      lines[gpsIndex] = 'Lokasi GPS: menunggu sinyal...';
    }
    return lines;
  }

  Widget _buildOverlayCard({
    required List<String> lines,
    required bool frozen,
    required List<Widget> actions,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.68),
        border: Border(
          top: BorderSide(color: Colors.white.withValues(alpha: 0.2)),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 210),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final line in lines)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Text(
                          line,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            height: 1.25,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (!frozen) ...[
              const SizedBox(height: 4),
              Text(
                'Waktu dan lokasi akan tercetak di foto saat tombol ditekan.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 14),
              ),
            ],
            const SizedBox(height: 12),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: actions),
          ],
        ),
      ),
    );
  }

  Widget _buildCameraError(CameraStartupException error) {
    final canOpenSettings = error.kind == CameraStartupFailure.permissionDenied;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              error.kind == CameraStartupFailure.permissionDenied
                  ? Icons.no_photography_outlined
                  : Icons.videocam_off_outlined,
              color: Colors.white70,
              size: 56,
            ),
            const SizedBox(height: 12),
            Text(
              error.message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                ElevatedButton.icon(
                  onPressed: () => unawaited(_initCamera()),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Coba Lagi'),
                ),
                if (canOpenSettings)
                  OutlinedButton.icon(
                    onPressed: () async {
                      final open = widget.openSettings;
                      if (open != null) {
                        await open();
                      } else {
                        await Geolocator.openAppSettings();
                      }
                    },
                    icon: const Icon(Icons.settings),
                    label: const Text('Buka Pengaturan'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white70),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CaptureButton extends StatelessWidget {
  final bool busy;
  final VoidCallback? onPressed;

  const _CaptureButton({required this.busy, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Ambil foto bukti',
      child: GestureDetector(
        onTap: onPressed,
        child: Container(
          width: 70,
          height: 70,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 4),
            color: Colors.white24,
          ),
          child: busy
              ? const Padding(
                  padding: const EdgeInsets.all(24),
                  child: CircularProgressIndicator(
                    color: Colors.white,
                    strokeWidth: 3,
                  ),
                )
              : const Icon(Icons.camera, color: Colors.white, size: 30),
        ),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  final String message;

  const _ErrorBanner({required this.message});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppTheme.errorColor.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        message,
        style: const TextStyle(color: Colors.white, fontSize: 14),
      ),
    );
  }
}
