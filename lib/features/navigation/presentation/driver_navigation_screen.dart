import 'dart:async';

import 'package:flutter/material.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:provider/provider.dart';

import 'package:dispatch_tracking/app/theme/app_theme.dart';
import 'package:dispatch_tracking/core/config/map_config.dart';
import 'package:dispatch_tracking/core/geo/geo_math.dart';
import 'package:dispatch_tracking/core/geo/geo_point.dart';
import 'package:dispatch_tracking/core/services/geocoding_service.dart';
import 'package:dispatch_tracking/core/services/routing_service.dart';
import 'package:dispatch_tracking/features/auth/presentation/auth_provider.dart';
import 'package:dispatch_tracking/features/navigation/domain/geoapify_place.dart';
import 'package:dispatch_tracking/features/navigation/domain/geocode_result.dart';
import 'package:dispatch_tracking/features/navigation/domain/navigation_formatters.dart';
import 'package:dispatch_tracking/features/navigation/domain/navigation_route.dart';
import 'package:dispatch_tracking/features/navigation/domain/navigation_target.dart';
import 'package:dispatch_tracking/features/navigation/presentation/navigation_controller.dart';
import 'package:dispatch_tracking/features/tasks/domain/task_model.dart';
import 'package:dispatch_tracking/features/tasks/presentation/task_provider.dart';
import 'package:dispatch_tracking/features/tracking/presentation/tracking_provider.dart';
import 'package:dispatch_tracking/features/tracking/presentation/vehicle_marker_icon.dart';

/// Driver navigation for one task.
///
/// The map is created once and only its GeoJSON sources change on GPS updates.
/// Position comes from the existing Supabase Realtime driver-location stream;
/// this screen never opens a second GPS stream or writes a second location.
class DriverNavigationScreen extends StatefulWidget {
  final String taskId;

  const DriverNavigationScreen({super.key, required this.taskId});

  @override
  State<DriverNavigationScreen> createState() => _DriverNavigationScreenState();
}

class _DriverNavigationScreenState extends State<DriverNavigationScreen>
    with WidgetsBindingObserver {
  static const Duration _styleLoadTimeout = Duration(seconds: 20);
  static const String _routeSource = 'navigation-route';
  static const String _routeLayer = 'navigation-route-line';
  static const String _driverSource = 'navigation-driver';
  static const String _driverLayer = 'navigation-driver-symbol';
  static const String _pickupSource = 'navigation-pickup';
  static const String _pickupLayer = 'navigation-pickup-circle';
  static const String _destinationSource = 'navigation-destination';
  static const String _destinationLayer = 'navigation-destination-circle';

  MapLibreMapController? _mapController;
  NavigationController? _nav;
  TrackingProvider? _tracking;
  TaskProvider? _taskProvider;
  Timer? _styleTimeout;

  bool _styleLoaded = false;
  bool _styleLoadFailed = false;
  bool _layersReady = false;
  bool _syncing = false;
  bool _syncQueued = false;
  bool _forceQueued = false;
  int _mapReloadToken = 0;
  String? _markerVehicleKey;

  String? _shownAmbiguityKey;
  GeoPoint? _lastSyncedPosition;
  NavigationRoute? _lastSyncedRoute;
  GeoapifyPlace? _lastSyncedPickup;
  GeoapifyPlace? _lastSyncedDestination;
  GeoPoint? _lastFollowedPosition;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    final nav = NavigationController(
      geocoding: context.read<GeocodingService>(),
      routing: context.read<RoutingService>(),
    );
    _nav = nav;

    _taskProvider = context.read<TaskProvider>();
    final selectedTask = _taskProvider!.selectedTask;
    if (selectedTask != null && selectedTask.taskId == widget.taskId) {
      // Apply before adding the listener so initState does not trigger a
      // redundant setState; async geocoding still notifies afterwards.
      nav.updateTask(selectedTask);
    } else {
      unawaited(_taskProvider!.listenToTask(widget.taskId));
    }

    nav.addListener(_onNavigationChanged);
    _taskProvider!.addListener(_onTaskChanged);

    _tracking = context.read<TrackingProvider>();
    _tracking!.addListener(_onTrackingChanged);

    if (MapConfig.hasApiKey) _startStyleTimeout();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final auth = context.read<AuthProvider>();
      unawaited(_tracking!.listenToDriverLocation(auth.userId));
      unawaited(_ensureTracking(auth.userId));
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _styleLoaded && _layersReady) {
      // A platform view can be recreated while the app is backgrounded. If it
      // survived, force the sources back into the live style.
      unawaited(_syncSources(force: true));
    }
  }

  @override
  void dispose() {
    _styleTimeout?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _nav?.removeListener(_onNavigationChanged);
    _taskProvider?.removeListener(_onTaskChanged);
    _tracking?.removeListener(_onTrackingChanged);
    _tracking?.stopListeningToDriverLocation();
    _nav?.dispose();
    // MapLibreMap owns and disposes the controller when it leaves the tree.
    super.dispose();
  }

  Future<void> _ensureTracking(String driverId) async {
    final tracking = _tracking;
    if (tracking == null || tracking.isTracking) return;
    await tracking.startTracking(driverId);
  }

  void _onTaskChanged() {
    if (!mounted) return;
    final task = _taskProvider?.selectedTask;
    if (task == null || task.taskId != widget.taskId) return;
    _nav?.updateTask(task);
    unawaited(_ensureMarkerImage());
  }

  void _onTrackingChanged() {
    if (!mounted) return;
    final location = _tracking?.driverLocation;
    if (location != null) {
      _nav?.updatePosition(GeoPoint(location.latitude, location.longitude));
    }
    setState(() {});
  }

  void _onNavigationChanged() {
    if (!mounted) return;
    setState(() {});
    unawaited(_syncSources());
    _scheduleAmbiguityDialog();
  }

  void _scheduleAmbiguityDialog() {
    final nav = _nav;
    final target = nav?.ambiguityTarget;
    final result = nav?.ambiguityResult;
    if (nav == null ||
        target == null ||
        result == null ||
        result.candidates.isEmpty) {
      return;
    }

    final key =
        '${target.name}|${result.place?.formattedAddress}|'
        '${result.place?.point}';
    if (_shownAmbiguityKey == key) return;
    _shownAmbiguityKey = key;

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) {
        _shownAmbiguityKey = null;
        return;
      }
      final chosen = await _showAmbiguityDialog(target, result);
      if (!mounted) return;
      _shownAmbiguityKey = null;
      if (chosen == null) {
        nav.rejectAmbiguity();
      } else {
        nav.confirmAmbiguity(chosen);
      }
    });
  }

  Future<GeoapifyPlace?> _showAmbiguityDialog(
    NavigationTarget target,
    GeocodeResult result,
  ) {
    final candidates = result.candidates;
    var selected = 0;

    return showDialog<GeoapifyPlace>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: Text('Konfirmasi lokasi ${target.label.toLowerCase()}'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Alamat pada tugas tidak dapat dipastikan sepenuhnya. '
                      'Pilih lokasi yang paling sesuai, atau perbaiki alamat '
                      'pada tugas terlebih dahulu.',
                    ),
                    const SizedBox(height: 8),
                    for (var i = 0; i < candidates.length; i++)
                      ListTile(
                        onTap: () => setDialogState(() => selected = i),
                        leading: Icon(
                          selected == i
                              ? Icons.radio_button_checked
                              : Icons.radio_button_unchecked,
                          color: selected == i
                              ? AppTheme.primaryColor
                              : Colors.grey,
                        ),
                        title: Text(candidates[i].formattedAddress),
                        subtitle: Text(
                          'Keyakinan '
                          '${(candidates[i].confidence * 100).round()}%',
                        ),
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Batal'),
                ),
                ElevatedButton(
                  onPressed: () =>
                      Navigator.of(dialogContext).pop(candidates[selected]),
                  child: const Text('Gunakan Lokasi Ini'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _startStyleTimeout() {
    _styleTimeout?.cancel();
    _styleTimeout = Timer(_styleLoadTimeout, () {
      if (!mounted || _styleLoaded) return;
      setState(() => _styleLoadFailed = true);
    });
  }

  void _onMapCreated(MapLibreMapController controller) {
    if (!mounted) return;
    _mapController = controller;
  }

  void _onStyleLoaded() {
    if (!mounted) return;
    _styleTimeout?.cancel();
    _styleLoaded = true;
    _styleLoadFailed = false;
    _layersReady = false;
    _lastSyncedPosition = null;
    _lastSyncedRoute = null;
    _lastSyncedPickup = null;
    _lastSyncedDestination = null;
    _lastFollowedPosition = null;
    setState(() {});
    unawaited(_setupLayers());
  }

  Future<void> _setupLayers() async {
    final controller = _mapController;
    if (controller == null || controller.isDisposed) return;

    try {
      final vehicleType = _nav?.task?.vehicleRequired;
      final vehicleKey = VehicleMarkerIcon.keyFor(vehicleType);
      final imageName = VehicleMarkerIcon.imageNameForKey(vehicleKey);
      await controller.addImage(
        imageName,
        await VehicleMarkerIcon.bytesForType(vehicleType),
      );
      _markerVehicleKey = vehicleKey;

      await controller.addGeoJsonSource(_routeSource, _emptyCollection());
      await controller.addLineLayer(
        _routeSource,
        _routeLayer,
        const LineLayerProperties(
          lineColor: '#1565C0',
          lineWidth: 5,
          lineCap: 'round',
          lineJoin: 'round',
        ),
      );

      await controller.addGeoJsonSource(_pickupSource, _emptyCollection());
      await controller.addCircleLayer(
        _pickupSource,
        _pickupLayer,
        const CircleLayerProperties(
          circleRadius: 8,
          circleColor: '#2E7D32',
          circleStrokeColor: '#FFFFFF',
          circleStrokeWidth: 2,
        ),
      );

      await controller.addGeoJsonSource(_destinationSource, _emptyCollection());
      await controller.addCircleLayer(
        _destinationSource,
        _destinationLayer,
        const CircleLayerProperties(
          circleRadius: 8,
          circleColor: '#C62828',
          circleStrokeColor: '#FFFFFF',
          circleStrokeWidth: 2,
        ),
      );

      await controller.addGeoJsonSource(_driverSource, _emptyCollection());
      await controller.addSymbolLayer(
        _driverSource,
        _driverLayer,
        SymbolLayerProperties(
          iconImage: imageName,
          iconSize: 0.9,
          iconAnchor: 'center',
          iconAllowOverlap: true,
          iconIgnorePlacement: true,
        ),
      );

      if (!mounted) return;
      _layersReady = true;
      setState(() {});
      await _syncSources(force: true);

      if (_nav?.follow == true && _nav?.position != null) {
        unawaited(_focusPosition());
      } else {
        unawaited(_fitRoute());
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _styleLoadFailed = true);
    }
  }

  /// Keeps the driver symbol in sync when the task arrives after the style.
  ///
  /// A cold start can render the map before TaskProvider has the vehicle type.
  /// Only a real vehicle-type change touches the layer, so normal GPS updates
  /// never rebuild it.
  Future<void> _ensureMarkerImage() async {
    final controller = _mapController;
    if (controller == null || controller.isDisposed || !_layersReady) return;

    final vehicleType = _nav?.task?.vehicleRequired;
    final vehicleKey = VehicleMarkerIcon.keyFor(vehicleType);
    if (vehicleKey == _markerVehicleKey) return;

    try {
      final imageName = VehicleMarkerIcon.imageNameForKey(vehicleKey);
      await controller.addImage(
        imageName,
        await VehicleMarkerIcon.bytesForType(vehicleType),
      );
      await controller.setLayerProperties(
        _driverLayer,
        SymbolLayerProperties(
          iconImage: imageName,
          iconSize: 0.9,
          iconAnchor: 'center',
          iconAllowOverlap: true,
          iconIgnorePlacement: true,
        ),
      );
      _markerVehicleKey = vehicleKey;
    } catch (_) {
      // A style reload recreates the image and layer from the latest task.
    }
  }

  Map<String, dynamic> _emptyCollection() {
    return <String, dynamic>{
      'type': 'FeatureCollection',
      'features': <Map<String, dynamic>>[],
    };
  }

  Map<String, dynamic> _pointCollection(double? latitude, double? longitude) {
    if (latitude == null || longitude == null) return _emptyCollection();
    return <String, dynamic>{
      'type': 'FeatureCollection',
      'features': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'Feature',
          'properties': <String, dynamic>{},
          'geometry': <String, dynamic>{
            'type': 'Point',
            'coordinates': <double>[longitude, latitude],
          },
        },
      ],
    };
  }

  Future<void> _syncSources({bool force = false}) async {
    if (!_styleLoaded || !_layersReady) return;
    final controller = _mapController;
    if (controller == null || controller.isDisposed) return;

    if (_syncing) {
      _syncQueued = true;
      _forceQueued = _forceQueued || force;
      return;
    }

    _syncing = true;
    try {
      final nav = _nav;
      if (nav == null) return;

      final position = nav.position;
      if (force || position != _lastSyncedPosition) {
        await controller.setGeoJsonSource(
          _driverSource,
          _pointCollection(position?.latitude, position?.longitude),
        );
        _lastSyncedPosition = position;
      }

      final route = nav.route;
      if (force || route != _lastSyncedRoute) {
        await controller.setGeoJsonSource(
          _routeSource,
          route?.toGeoJson() ?? _emptyCollection(),
        );
        _lastSyncedRoute = route;
        if (route != null && !nav.follow) {
          unawaited(_fitRoute());
        }
      }

      final pickup = nav.pickupPlace;
      if (force || pickup != _lastSyncedPickup) {
        await controller.setGeoJsonSource(
          _pickupSource,
          _pointCollection(pickup?.point.latitude, pickup?.point.longitude),
        );
        _lastSyncedPickup = pickup;
      }

      final destination = nav.destinationPlace;
      if (force || destination != _lastSyncedDestination) {
        await controller.setGeoJsonSource(
          _destinationSource,
          _pointCollection(
            destination?.point.latitude,
            destination?.point.longitude,
          ),
        );
        _lastSyncedDestination = destination;
      }

      if (nav.follow && position != null) {
        final last = _lastFollowedPosition;
        if (last == null || distanceMeters(last, position) >= 1.0) {
          _lastFollowedPosition = position;
          await controller.moveCamera(
            CameraUpdate.newLatLng(
              LatLng(position.latitude, position.longitude),
            ),
          );
        }
      }
    } catch (_) {
      // A disposed or reloaded map rejects source updates. The next
      // onStyleLoaded callback recreates every source and layer.
    } finally {
      _syncing = false;
      if (_syncQueued && mounted) {
        _syncQueued = false;
        final forceNext = _forceQueued;
        _forceQueued = false;
        unawaited(_syncSources(force: forceNext));
      }
    }
  }

  void _onCameraMoveStarted(CameraMoveReason reason) {
    if (reason == CameraMoveReason.gesture && _nav?.follow == true) {
      _nav?.onUserMapGesture();
    }
  }

  Future<void> _recenter() async {
    _nav?.setFollow(true);
    _lastFollowedPosition = null;
    await _focusPosition();
  }

  Future<void> _focusPosition() async {
    final controller = _mapController;
    final position = _nav?.position;
    if (controller == null || controller.isDisposed) return;
    if (position == null) {
      await _fitRoute();
      return;
    }

    _lastFollowedPosition = position;
    await controller.animateCamera(
      CameraUpdate.newLatLngZoom(
        LatLng(position.latitude, position.longitude),
        16.0,
      ),
    );
  }

  Future<void> _fitRoute() async {
    final controller = _mapController;
    if (controller == null || controller.isDisposed) return;

    final nav = _nav;
    final points = <GeoPoint>[
      ...?nav?.route?.points,
      if (nav?.position != null) nav!.position!,
      if (nav?.pickupPlace != null) nav!.pickupPlace!.point,
      if (nav?.destinationPlace != null) nav!.destinationPlace!.point,
    ];
    if (points.isEmpty) return;

    if (points.length == 1) {
      final point = points.first;
      await controller.animateCamera(
        CameraUpdate.newLatLngZoom(
          LatLng(point.latitude, point.longitude),
          15.0,
        ),
      );
      return;
    }

    var minLat = 90.0;
    var maxLat = -90.0;
    var minLng = 180.0;
    var maxLng = -180.0;
    for (final point in points) {
      if (point.latitude < minLat) minLat = point.latitude;
      if (point.latitude > maxLat) maxLat = point.latitude;
      if (point.longitude < minLng) minLng = point.longitude;
      if (point.longitude > maxLng) maxLng = point.longitude;
    }

    await controller.animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(
          southwest: LatLng(minLat, minLng),
          northeast: LatLng(maxLat, maxLng),
        ),
        left: 48,
        top: 88,
        right: 48,
        bottom: 48,
      ),
    );
  }

  void _retryMap() {
    _styleTimeout?.cancel();
    setState(() {
      _mapController = null;
      _styleLoaded = false;
      _styleLoadFailed = false;
      _layersReady = false;
      _lastSyncedPosition = null;
      _lastSyncedRoute = null;
      _lastSyncedPickup = null;
      _lastSyncedDestination = null;
      _lastFollowedPosition = null;
      _mapReloadToken++;
    });
    if (MapConfig.hasApiKey) _startStyleTimeout();
  }

  @override
  Widget build(BuildContext context) {
    final nav = _nav!;
    final task = nav.task;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Navigasi'),
        actions: [
          IconButton(
            tooltip: 'Hitung ulang rute',
            icon: const Icon(Icons.refresh),
            onPressed: nav.isLoading
                ? null
                : () => unawaited(nav.requestRouteRecalculation()),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                if (!MapConfig.hasApiKey)
                  _buildMissingKeyState()
                else if (_styleLoadFailed)
                  _buildMapErrorState()
                else
                  _buildMap(),
                if (MapConfig.hasApiKey && !_styleLoaded && !_styleLoadFailed)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: ColoredBox(
                        color: Colors.white.withValues(alpha: 0.72),
                        child: const Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              CircularProgressIndicator(),
                              SizedBox(height: 12),
                              Text('Memuat peta...'),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  left: 8,
                  right: 56,
                  bottom: 8,
                  child: _buildAttributionBadge(),
                ),
                Positioned(
                  right: 12,
                  bottom: 12,
                  child: FloatingActionButton.small(
                    heroTag: 'navigation-recenter',
                    tooltip: 'Pusatkan ke lokasi driver',
                    onPressed: () => unawaited(_recenter()),
                    child: Icon(
                      nav.follow
                          ? Icons.my_location
                          : Icons.center_focus_strong,
                    ),
                  ),
                ),
                Positioned(
                  left: 8,
                  right: 8,
                  top: 8,
                  child: _buildModeChip(nav),
                ),
              ],
            ),
          ),
          _buildPanel(nav, task),
        ],
      ),
    );
  }

  Widget _buildMap() {
    final position = _nav?.position;
    final initialLatitude = position?.latitude ?? MapConfig.defaultLatitude;
    final initialLongitude = position?.longitude ?? MapConfig.defaultLongitude;

    return MapLibreMap(
      key: ValueKey<String>('navigation-map-$_mapReloadToken'),
      styleString: MapConfig.styleUrl!,
      initialCameraPosition: CameraPosition(
        target: LatLng(initialLatitude, initialLongitude),
        zoom: 15.0,
      ),
      onMapCreated: _onMapCreated,
      onStyleLoadedCallback: _onStyleLoaded,
      onCameraMoveStarted: _onCameraMoveStarted,
      myLocationEnabled: false,
      compassEnabled: true,
      attributionEnabled: true,
      attributionButtonPosition: AttributionButtonPosition.bottomRight,
      foregroundLoadColor: Colors.grey.shade100,
    );
  }

  Widget _buildModeChip(NavigationController nav) {
    final trackingError = _tracking?.error;
    final label =
        trackingError ??
        (!nav.hasPosition
            ? 'Menunggu lokasi driver...'
            : nav.follow
            ? 'Mengikuti lokasi driver'
            : 'Mode jelajah - geser peta bebas');

    final color = trackingError != null
        ? AppTheme.errorColor
        : nav.follow
        ? AppTheme.primaryColor
        : AppTheme.warningFg;

    return Align(
      alignment: Alignment.topLeft,
      child: Card(
        margin: EdgeInsets.zero,
        color: Colors.white.withValues(alpha: 0.94),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                trackingError != null
                    ? Icons.location_off
                    : nav.follow
                    ? Icons.gps_fixed
                    : Icons.explore,
                size: 16,
                color: color,
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: AppTheme.typeMeta,
                    color: color,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPanel(NavigationController nav, Task? task) {
    final route = nav.route;
    final routeError = nav.routeError;
    final addressError = nav.activeError;
    final trackingError = _tracking?.error;

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 10,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      task?.displayTitle ?? 'Navigasi tugas',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text(
                    'Profil ${nav.profile.label}',
                    style: TextStyle(fontSize: AppTheme.typeMeta, color: AppTheme.textMuted),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SegmentedButton<NavigationTarget>(
                segments: const [
                  ButtonSegment<NavigationTarget>(
                    value: NavigationTarget.pickup,
                    icon: Icon(Icons.storefront, size: 16),
                    label: Text('Pengambilan'),
                  ),
                  ButtonSegment<NavigationTarget>(
                    value: NavigationTarget.destination,
                    icon: Icon(Icons.flag, size: 16),
                    label: Text('Tujuan'),
                  ),
                ],
                selected: <NavigationTarget>{nav.target},
                onSelectionChanged: (selection) {
                  if (selection.isNotEmpty) nav.setTarget(selection.first);
                },
              ),
              const SizedBox(height: 8),
              _buildAddressRow(nav),
              if (nav.isGeocoding) ...[
                const SizedBox(height: 8),
                const LinearProgressIndicator(),
                const SizedBox(height: 4),
                Text(
                  'Mencari koordinat alamat...',
                  style: TextStyle(fontSize: AppTheme.typeMeta, color: AppTheme.textMuted),
                ),
              ],
              if (route != null) ...[
                const SizedBox(height: 8),
                _buildRouteSummary(nav, route),
              ],
              if (nav.isRouting) ...[
                const SizedBox(height: 8),
                const LinearProgressIndicator(),
                const SizedBox(height: 4),
                Text(
                  'Menghitung rute...',
                  style: TextStyle(fontSize: AppTheme.typeMeta, color: AppTheme.textMuted),
                ),
              ],
              if (addressError != null) ...[
                const SizedBox(height: 8),
                _buildErrorRow(
                  addressError,
                  onRetry: () => unawaited(nav.retryGeocoding()),
                ),
              ],
              if (routeError != null) ...[
                const SizedBox(height: 8),
                _buildErrorRow(
                  routeError,
                  onRetry: () => unawaited(nav.requestRouteRecalculation()),
                ),
              ],
              if (trackingError != null) ...[
                const SizedBox(height: 8),
                _buildErrorRow(
                  trackingError,
                  onRetry: () {
                    final auth = context.read<AuthProvider>();
                    unawaited(_tracking!.startTracking(auth.userId));
                  },
                ),
              ],
              if (!nav.hasPosition) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Menunggu lokasi driver. Pastikan izin lokasi aktif.',
                        style: TextStyle(fontSize: AppTheme.typeMeta, color: AppTheme.textMuted),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 8),
              Text(
                'Perkiraan rute Geoapify. Tidak memakai lalu lintas langsung '
                'dan tidak memberikan navigasi belok demi belok.',
                style: TextStyle(fontSize: AppTheme.typeMeta, color: AppTheme.textMuted),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAddressRow(NavigationController nav) {
    final place = nav.activePlace;
    final raw = nav.activeAddress;
    final formatted = place?.formattedAddress;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          nav.target == NavigationTarget.pickup ? Icons.storefront : Icons.flag,
          size: 18,
          color: nav.target == NavigationTarget.pickup
              ? AppTheme.successColor
              : AppTheme.errorColor,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                raw.isEmpty ? 'Alamat belum diisi pada tugas.' : raw,
                style: const TextStyle(fontSize: AppTheme.typeMeta),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (formatted != null && formatted != raw)
                Text(
                  'Terdeteksi: $formatted',
                  style: TextStyle(fontSize: AppTheme.typeMeta, color: AppTheme.textMuted),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              if (place != null)
                Text(
                  'Keyakinan lokasi ${(place.confidence * 100).round()}%',
                  style: TextStyle(
                    fontSize: AppTheme.typeMeta,
                    color: place.isReliable
                        ? AppTheme.successColor
                        : AppTheme.warningFg,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildRouteSummary(NavigationController nav, NavigationRoute route) {
    return Card(
      margin: EdgeInsets.zero,
      color: AppTheme.primaryColor.withValues(alpha: 0.06),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            const Icon(Icons.alt_route, color: AppTheme.primaryColor),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${formatDistance(route.distanceMeters)}  •  '
                    '${formatDuration(route.duration)}',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    'Perkiraan tiba '
                    '${formatEtaClock(nav.clockNow, route.duration)}',
                    style: TextStyle(fontSize: AppTheme.typeMeta, color: AppTheme.textMuted),
                  ),
                ],
              ),
            ),
            if (nav.follow)
              const Tooltip(
                message: 'Kamera mengikuti lokasi driver',
                child: Icon(Icons.gps_fixed, size: 18),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorRow(String message, {required VoidCallback onRetry}) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
      decoration: BoxDecoration(
        color: AppTheme.errorColor.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline, size: 16, color: AppTheme.errorColor),
          const SizedBox(width: 4),
          Expanded(child: Text(message, style: const TextStyle(fontSize: AppTheme.typeMeta))),
          TextButton(onPressed: onRetry, child: const Text('Coba Lagi')),
        ],
      ),
    );
  }

  Widget _buildMissingKeyState() {
    final nav = _nav;
    return Container(
      color: Colors.grey[100],
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.map_outlined, size: 64, color: Colors.grey[400]),
              const SizedBox(height: 12),
              Text(
                'Peta belum dikonfigurasi',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textMuted,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 4),
              Text(
                'Hubungi administrator aplikasi untuk mengaktifkannya.',
                style: TextStyle(fontSize: AppTheme.typeMeta, color: AppTheme.textMuted),
                textAlign: TextAlign.center,
              ),
              if (nav != null && nav.activeAddress.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  'Alamat ${nav.target.label.toLowerCase()}: '
                  '${nav.activeAddress}',
                  style: TextStyle(fontSize: AppTheme.typeMeta, color: AppTheme.textMuted),
                  textAlign: TextAlign.center,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMapErrorState() {
    return ColoredBox(
      color: Colors.grey[100]!,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.map_outlined, size: 64, color: Colors.grey[400]),
              const SizedBox(height: 12),
              Text(
                'Peta atau rute tidak dapat dimuat',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textMuted,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 4),
              Text(
                'Periksa koneksi internet dan konfigurasi Geoapify.',
                style: TextStyle(fontSize: AppTheme.typeMeta, color: AppTheme.textMuted),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: _retryMap,
                icon: const Icon(Icons.refresh),
                label: const Text('Coba Lagi'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAttributionBadge() {
    return IgnorePointer(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.88),
          borderRadius: BorderRadius.circular(4),
        ),
        child: const Text(
          MapConfig.attributionText,
          maxLines: 2,
          style: TextStyle(fontSize: 9, color: Colors.black87),
        ),
      ),
    );
  }
}
