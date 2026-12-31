import 'dart:async';

import 'package:flutter/material.dart';
import 'package:dispatch_tracking/core/utils/app_time.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:provider/provider.dart';

import 'package:dispatch_tracking/app/theme/app_theme.dart';
import 'package:dispatch_tracking/core/config/map_config.dart';
import 'package:dispatch_tracking/core/constants/app_constants.dart';
import 'package:dispatch_tracking/core/utils/vehicle_icons.dart';
import 'package:dispatch_tracking/core/utils/widgets.dart';
import 'package:dispatch_tracking/features/drivers/domain/driver_model.dart';
import 'package:dispatch_tracking/features/drivers/presentation/driver_provider.dart';
import 'package:dispatch_tracking/features/tracking/domain/driver_location_model.dart';
import 'package:dispatch_tracking/features/tracking/domain/location_freshness.dart';
import 'package:dispatch_tracking/features/tracking/domain/tracking_marker.dart';
import 'package:dispatch_tracking/features/tracking/presentation/tracking_provider.dart';
import 'package:dispatch_tracking/features/tracking/presentation/vehicle_marker_icon.dart';

/// Admin live tracking map screen backed by MapLibre and a Geoapify style.
class AdminTrackingScreen extends StatefulWidget {
  const AdminTrackingScreen({
    super.key,
    this.freshnessPolicy = const LocationFreshnessPolicy(),
    this.clock = DateTime.now,
  });

  /// Timestamp rules shown to the admin. Configurable so tests can pin time.
  final LocationFreshnessPolicy freshnessPolicy;
  final DateTime Function() clock;

  @override
  State<AdminTrackingScreen> createState() => _AdminTrackingScreenState();
}

class _AdminTrackingScreenState extends State<AdminTrackingScreen> {
  static const Duration _styleLoadTimeout = Duration(seconds: 20);

  MapLibreMapController? _mapController;
  TrackingProvider? _trackingProvider;
  DriverProvider? _driverProvider;
  Timer? _styleTimeout;
  Timer? _freshnessTimer;

  bool _styleLoaded = false;
  bool _styleLoadFailed = false;
  bool _imagesLoaded = false;
  bool _syncingMarkers = false;
  bool _syncQueued = false;
  int _mapReloadToken = 0;

  String? _selectedDriverId;

  final Map<String, Symbol> _symbolsByDriverId = {};
  final Map<String, TrackingMarker> _markersByDriverId = {};
  final Set<String> _loadedImageNames = {};

  @override
  void initState() {
    super.initState();

    final trackingProvider = context.read<TrackingProvider>();
    _trackingProvider = trackingProvider;
    trackingProvider.addListener(_onTrackingDataChanged);
    unawaited(trackingProvider.listenToAllLocations());

    final driverProvider = context.read<DriverProvider>();
    _driverProvider = driverProvider;
    driverProvider.addListener(_onTrackingDataChanged);
    if (driverProvider.drivers.isEmpty) {
      // Loading notifies the provider synchronously; defer it so the first
      // build is not marked dirty while it is still running.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && driverProvider.drivers.isEmpty) {
          unawaited(driverProvider.loadDrivers());
        }
      });
    }

    if (MapConfig.hasApiKey) _startStyleTimeout();

    // Freshness is time-based, so re-evaluate it even when no new Realtime
    // row arrives. This only touches Flutter widgets and the marker diff.
    _freshnessTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (!mounted) return;
      setState(() {});
      unawaited(_syncMarkers());
    });
  }

  @override
  void dispose() {
    _styleTimeout?.cancel();
    _freshnessTimer?.cancel();
    _trackingProvider?.removeListener(_onTrackingDataChanged);
    _driverProvider?.removeListener(_onTrackingDataChanged);
    _mapController?.onSymbolTapped.remove(_onSymbolTapped);
    // MapLibreMap owns and disposes the controller when its widget is removed.
    super.dispose();
  }

  void _startStyleTimeout() {
    _styleTimeout?.cancel();
    _styleTimeout = Timer(_styleLoadTimeout, () {
      if (!mounted || _styleLoaded) return;
      setState(() => _styleLoadFailed = true);
    });
  }

  void _onTrackingDataChanged() {
    if (!mounted) return;
    unawaited(_syncMarkers());
  }

  void _onMapCreated(MapLibreMapController controller) {
    if (!mounted) return;
    _mapController = controller;
    controller.onSymbolTapped.add(_onSymbolTapped);
  }

  void _onStyleLoaded() {
    if (!mounted) return;

    _styleTimeout?.cancel();
    _imagesLoaded = false;
    _loadedImageNames.clear();
    _symbolsByDriverId.clear();
    _markersByDriverId.clear();

    setState(() {
      _styleLoaded = true;
      _styleLoadFailed = false;
    });
    unawaited(_syncMarkers());
  }

  void _retryMap() {
    _styleTimeout?.cancel();
    _mapController?.onSymbolTapped.remove(_onSymbolTapped);
    _mapController = null;

    setState(() {
      _styleLoaded = false;
      _styleLoadFailed = false;
      _imagesLoaded = false;
      _loadedImageNames.clear();
      _symbolsByDriverId.clear();
      _markersByDriverId.clear();
      _selectedDriverId = null;
      _mapReloadToken++;
    });

    if (MapConfig.hasApiKey) _startStyleTimeout();
  }

  void _onSymbolTapped(Symbol symbol) {
    if (!mounted) return;

    final driverId = symbol.data?['driverId'];
    if (driverId is! String || driverId.isEmpty) return;

    setState(() => _selectedDriverId = driverId);
  }

  Map<String, Driver> _driversById(List<Driver> drivers) {
    return {for (final driver in drivers) driver.id: driver};
  }

  Future<void> _syncMarkers() async {
    if (!mounted || !_styleLoaded) return;

    final controller = _mapController;
    if (controller == null || controller.isDisposed) return;

    if (_syncingMarkers) {
      _syncQueued = true;
      return;
    }

    _syncingMarkers = true;
    try {
      do {
        _syncQueued = false;
        await _syncMarkersOnce(controller);
      } while (_syncQueued && mounted && _styleLoaded);
    } finally {
      _syncingMarkers = false;
    }
  }

  Future<void> _syncMarkersOnce(MapLibreMapController controller) async {
    final driversById = _driversById(
      _driverProvider?.drivers ?? const <Driver>[],
    );
    final nextMarkers = buildTrackingMarkers(
      locations: _trackingProvider?.allLocations ?? const {},
      driversById: driversById,
      freshnessPolicy: widget.freshnessPolicy,
      now: widget.clock(),
    );
    final diff = diffTrackingMarkers(_markersByDriverId, nextMarkers);

    if (controller.isDisposed || !mounted || !_styleLoaded) return;
    await _ensureMarkerImages(controller);

    for (final driverId in diff.removed) {
      if (controller.isDisposed || !mounted || !_styleLoaded) return;
      final symbol = _symbolsByDriverId.remove(driverId);
      if (symbol != null) {
        try {
          await controller.removeSymbol(symbol);
        } catch (_) {
          // A disposed/reloaded map cannot remove the old symbol; the style
          // reload has already removed it on the platform side.
        }
      }
      _markersByDriverId.remove(driverId);
    }

    for (final marker in diff.added.values) {
      if (controller.isDisposed || !mounted || !_styleLoaded) return;
      await _addMarker(controller, marker);
    }

    for (final marker in diff.updated.values) {
      if (controller.isDisposed || !mounted || !_styleLoaded) return;
      final symbol = _symbolsByDriverId[marker.driverId];
      if (symbol == null) {
        await _addMarker(controller, marker);
      } else {
        try {
          await controller.updateSymbol(symbol, _optionsFor(marker));
          _markersByDriverId[marker.driverId] = marker;
        } catch (_) {
          // Leave the old visual state in place so the next data update retries.
        }
      }
    }
  }

  Future<void> _ensureMarkerImages(MapLibreMapController controller) async {
    if (_imagesLoaded) return;

    try {
      for (final vehicleType in <String?>[null, ...AppConstants.vehicleTypes]) {
        final name = VehicleMarkerIcon.imageNameForType(vehicleType);
        if (_loadedImageNames.contains(name)) continue;

        final bytes = await VehicleMarkerIcon.bytesForType(vehicleType);
        await controller.addImage(name, bytes);
        _loadedImageNames.add(name);
      }
      _imagesLoaded = true;
    } catch (_) {
      // Leave _imagesLoaded false; the next data update retries the missing
      // images instead of surfacing an unhandled async error.
    }
  }

  Future<void> _addMarker(
    MapLibreMapController controller,
    TrackingMarker marker,
  ) async {
    try {
      final symbol = await controller.addSymbol(
        _optionsFor(marker),
        <String, dynamic>{'driverId': marker.driverId},
      );
      _symbolsByDriverId[marker.driverId] = symbol;
      _markersByDriverId[marker.driverId] = marker;
    } catch (_) {
      // The next realtime update retries this marker.
    }
  }

  SymbolOptions _optionsFor(TrackingMarker marker) {
    return SymbolOptions(
      geometry: LatLng(marker.latitude, marker.longitude),
      iconImage: VehicleMarkerIcon.imageNameForKey(marker.vehicleKey),
      iconSize: 1.0,
      iconAnchor: 'center',
      // A stale position is still the last known position, but it must not
      // look like a live update.
      iconOpacity: marker.isFresh ? 1.0 : 0.45,
    );
  }

  void _fitBoundsToMarkers(Iterable<DriverLocation> locations) {
    final controller = _mapController;
    if (controller == null || controller.isDisposed || locations.isEmpty) {
      return;
    }

    if (locations.length == 1) {
      final location = locations.first;
      unawaited(
        controller.animateCamera(
          CameraUpdate.newLatLngZoom(
            LatLng(location.latitude, location.longitude),
            15.0,
          ),
        ),
      );
      return;
    }

    double minLat = 90, maxLat = -90, minLng = 180, maxLng = -180;
    for (final location in locations) {
      if (location.latitude < minLat) minLat = location.latitude;
      if (location.latitude > maxLat) maxLat = location.latitude;
      if (location.longitude < minLng) minLng = location.longitude;
      if (location.longitude > maxLng) maxLng = location.longitude;
    }

    unawaited(
      controller.animateCamera(
        CameraUpdate.newLatLngBounds(
          LatLngBounds(
            southwest: LatLng(minLat, minLng),
            northeast: LatLng(maxLat, maxLng),
          ),
          left: 60,
          top: 60,
          right: 60,
          bottom: 60,
        ),
      ),
    );
  }

  void _focusDriver(String driverId, DriverLocation location) {
    setState(() => _selectedDriverId = driverId);
    final controller = _mapController;
    if (controller == null || controller.isDisposed) return;

    unawaited(
      controller.animateCamera(
        CameraUpdate.newLatLngZoom(
          LatLng(location.latitude, location.longitude),
          16.0,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final driversById = _driversById(context.watch<DriverProvider>().drivers);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Posisi Driver'),
        automaticallyImplyLeading: false,
        actions: [
          Consumer<TrackingProvider>(
            builder: (context, trackingProvider, _) {
              return IconButton(
                icon: const Icon(Icons.center_focus_strong),
                tooltip: 'Pusatkan ke semua driver',
                onPressed: trackingProvider.allLocations.isNotEmpty
                    ? () => _fitBoundsToMarkers(
                        trackingProvider.allLocations.values,
                      )
                    : null,
              );
            },
          ),
        ],
      ),
      body: Consumer<TrackingProvider>(
        builder: (context, trackingProvider, _) {
          if (trackingProvider.error != null) {
            return ErrorStateWidget(
              message: trackingProvider.error!,
              onRetry: () => trackingProvider.listenToAllLocations(),
            );
          }

          final locations = trackingProvider.allLocations;

          return Column(
            children: [
              Expanded(flex: 3, child: _buildMapArea(locations, driversById)),
              if (locations.isNotEmpty)
                Expanded(
                  flex: 1,
                  child: _buildDriverPanel(locations, driversById),
                ),
              if (locations.isEmpty)
                Expanded(flex: 1, child: _buildEmptyState()),
            ],
          );
        },
      ),
    );
  }

  Widget _buildMapArea(
    Map<String, DriverLocation> locations,
    Map<String, Driver> driversById,
  ) {
    final styleUrl = MapConfig.styleUrl;
    if (styleUrl == null) {
      return _buildMissingKeyState(locations);
    }

    final selectedDriverId = _selectedDriverId;
    final selectedLocation = selectedDriverId == null
        ? null
        : locations[selectedDriverId];
    final selectedDriver = selectedDriverId == null
        ? null
        : driversById[selectedDriverId];

    return Stack(
      children: [
        Positioned.fill(
          child: MapLibreMap(
            key: ValueKey<int>(_mapReloadToken),
            styleString: styleUrl,
            initialCameraPosition: const CameraPosition(
              target: LatLng(
                MapConfig.defaultLatitude,
                MapConfig.defaultLongitude,
              ),
              zoom: MapConfig.defaultZoom,
            ),
            onMapCreated: _onMapCreated,
            onStyleLoadedCallback: _onStyleLoaded,
            myLocationEnabled: false,
            compassEnabled: true,
            attributionEnabled: true,
            attributionButtonPosition: AttributionButtonPosition.bottomRight,
            foregroundLoadColor: Colors.grey.shade100,
          ),
        ),
        if (!_styleLoaded)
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
        if (_styleLoadFailed)
          Positioned.fill(child: _buildMapErrorState(locations)),
        if (selectedLocation != null)
          Positioned(
            left: 8,
            right: 8,
            top: 8,
            child: _buildSelectedDriverCard(
              selectedDriverId!,
              selectedDriver,
              selectedLocation,
            ),
          ),
        Positioned(
          left: 8,
          bottom: 8,
          right: 48,
          child: _buildAttributionBadge(),
        ),
      ],
    );
  }

  Widget _buildMissingKeyState(Map<String, DriverLocation> locations) {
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
              const SizedBox(height: 6),
              Text(
                'Peta belum bisa dibuka. Hubungi administrator aplikasi.',
                style: TextStyle(fontSize: 14, color: Colors.grey[7]),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              if (locations.isNotEmpty)
                Text(
                  '${locations.length} driver terlihat',
                  style: TextStyle(
                    fontSize: 14,
                    color: AppTheme.primaryColor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMapErrorState(Map<String, DriverLocation> locations) {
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
                'Peta tidak dapat dimuat',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textMuted,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Text(
                'Periksa koneksi internet dan konfigurasi Geoapify.',
                style: TextStyle(fontSize: 14, color: Colors.grey[7]),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: _retryMap,
                icon: const Icon(Icons.refresh),
                label: const Text('Coba Lagi'),
              ),
              if (locations.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  '${locations.length} driver terlihat',
                  style: TextStyle(
                    fontSize: 14,
                    color: AppTheme.primaryColor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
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

  Widget _buildSelectedDriverCard(
    String driverId,
    Driver? driver,
    DriverLocation location,
  ) {
    final lastUpdate = location.updatedAt;
    final freshness = widget.freshnessPolicy.stateFor(
      lastUpdate,
      now: widget.clock(),
    );
    final isFresh = freshness == LocationFreshness.fresh;
    final driverName = driver?.name ?? _shortDriverId(driverId);

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
        child: Row(
          children: [
            CircleAvatar(
              radius: 16,
              backgroundColor: isFresh ? Colors.green : Colors.orange,
              child: Icon(
                vehicleIconFor(driver?.vehicleType),
                size: 18,
                color: Colors.white,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          driverName,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 6),
                      _FreshnessBadge(
                        isFresh: isFresh,
                        ageLabel: LocationFreshnessPolicy.describeAge(
                          lastUpdate,
                          now: widget.clock(),
                        ),
                      ),
                    ],
                  ),
                  Text(
                    driver == null
                        ? 'Update: ${AppTime.format(lastUpdate, 'HH:mm:ss')}'
                        : '${driver.vehicleType} • ${AppTime.format(lastUpdate, 'HH:mm:ss')}',
                    style: TextStyle(fontSize: 13, color: AppTheme.textMuted),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Tutup',
              icon: const Icon(Icons.close, size: 18),
              onPressed: () => setState(() => _selectedDriverId = null),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.location_off, size: 48, color: Colors.grey[400]),
          const SizedBox(height: 8),
          Text(
            'Belum ada lokasi driver',
            style: TextStyle(color: AppTheme.textMuted, fontSize: 16),
          ),
          const SizedBox(height: 4),
          Text(
            'Driver yang membagikan lokasi akan muncul di peta, '
            'termasuk saat tidak memiliki tugas',
            style: TextStyle(color: AppTheme.textMuted, fontSize: 14),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _buildDriverPanel(
    Map<String, DriverLocation> locations,
    Map<String, Driver> driversById,
  ) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 8,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text(
              '${locations.length} Driver Terlihat',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
            ),
          ),
          Expanded(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              itemCount: locations.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final driverId = locations.keys.elementAt(index);
                final location = locations[driverId]!;
                final driver = driversById[driverId];
                final lastUpdate = location.updatedAt;
                final isFresh = widget.freshnessPolicy.isFresh(
                  lastUpdate,
                  now: widget.clock(),
                );
                final ageLabel = LocationFreshnessPolicy.describeAge(
                  lastUpdate,
                  now: widget.clock(),
                );
                final isSelected = _selectedDriverId == driverId;

                return GestureDetector(
                  onTap: () => _focusDriver(driverId, location),
                  child: Container(
                    width: 160,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? AppTheme.primaryColor.withValues(alpha: 0.1)
                          : Colors.grey[50],
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: isSelected
                            ? AppTheme.primaryColor
                            : Colors.grey[300]!,
                        width: isSelected ? 2 : 1,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            CircleAvatar(
                              radius: 12,
                              backgroundColor: isFresh
                                  ? Colors.green
                                  : Colors.orange,
                              child: Icon(
                                vehicleIconFor(driver?.vehicleType),
                                size: 14,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                driver?.name ?? _shortDriverId(driverId),
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        if (driver != null)
                          Text(
                            driver.vehicleType,
                            style: TextStyle(
                              fontSize: 14,
                              color: AppTheme.textMuted,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            Icon(
                              isFresh ? Icons.circle : Icons.history_toggle_off,
                              size: 8,
                              color: isFresh ? Colors.green : Colors.orange,
                            ),
                            const SizedBox(width: 3),
                            Expanded(
                              child: Text(
                                isFresh ? 'Aktif' : 'Tidak ada update \u2022 $ageLabel',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: isFresh
                                      ? Colors.green[700]
                                      : Colors.orange[800],
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          AppTime.format(lastUpdate, 'HH:mm:ss'),
                          style: TextStyle(
                            fontSize: 14,
                            color: AppTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  String _shortDriverId(String driverId) {
    return driverId.length > 8 ? '${driverId.substring(0, 8)}...' : driverId;
  }
}

class _FreshnessBadge extends StatelessWidget {
  final bool isFresh;
  final String ageLabel;

  const _FreshnessBadge({required this.isFresh, required this.ageLabel});

  @override
  Widget build(BuildContext context) {
    final color = isFresh ? Colors.green : Colors.orange;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        isFresh ? 'Aktif' : 'Tidak ada update \u2022 $ageLabel',
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: isFresh ? Colors.green[800] : Colors.orange[900],
        ),
      ),
    );
  }
}
