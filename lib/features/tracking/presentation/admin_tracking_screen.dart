import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:dispatch_tracking/features/tracking/presentation/tracking_provider.dart';
import 'package:dispatch_tracking/features/tracking/domain/driver_location_model.dart';
import 'package:dispatch_tracking/features/tracking/presentation/vehicle_marker_icon.dart';
import 'package:dispatch_tracking/features/drivers/presentation/driver_provider.dart';
import 'package:dispatch_tracking/features/drivers/domain/driver_model.dart';
import 'package:dispatch_tracking/core/constants/app_constants.dart';
import 'package:dispatch_tracking/core/utils/vehicle_icons.dart';
import 'package:dispatch_tracking/core/utils/widgets.dart';
import 'package:dispatch_tracking/app/theme/app_theme.dart';
import 'package:intl/intl.dart';

/// Admin live tracking map screen — displays driver markers on Google Maps.
/// Requires Google Maps API key configured in AndroidManifest.xml.
/// Falls back gracefully if Maps fails to initialize.
class AdminTrackingScreen extends StatefulWidget {
  const AdminTrackingScreen({super.key});

  @override
  State<AdminTrackingScreen> createState() => _AdminTrackingScreenState();
}

class _AdminTrackingScreenState extends State<AdminTrackingScreen> {
  GoogleMapController? _mapController;
  bool _mapError = false;
  String? _selectedDriverId;
  final Map<String, BitmapDescriptor> _vehicleMarkerIcons = {};

  static const CameraPosition _defaultCamera = CameraPosition(
    target: LatLng(-6.200000, 106.816666), // Jakarta default
    zoom: 12.0,
  );

  @override
  void initState() {
    super.initState();
    context.read<TrackingProvider>().listenToAllLocations();
    final driverProvider = context.read<DriverProvider>();
    if (driverProvider.drivers.isEmpty) {
      driverProvider.loadDrivers();
    }
    _loadVehicleMarkerIcons();
  }

  Future<void> _loadVehicleMarkerIcons() async {
    for (final type in <String?>[null, ...AppConstants.vehicleTypes]) {
      final key = VehicleMarkerIcon.keyFor(type);
      _vehicleMarkerIcons[key] = await VehicleMarkerIcon.forType(type);
    }
    if (mounted) setState(() {});
  }

  Map<String, Driver> _driversById(List<Driver> drivers) {
    return {for (final driver in drivers) driver.id: driver};
  }

  @override
  void dispose() {
    _mapController?.dispose();
    super.dispose();
  }

  Set<Marker> _buildMarkers(
    Map<String, DriverLocation> locations,
    Map<String, Driver> driversById,
  ) {
    return locations.entries.map((entry) {
      final driverId = entry.key;
      final location = entry.value;
      final driver = driversById[driverId];
      final lastUpdate = DateTime.fromMillisecondsSinceEpoch(
        location.timestamp,
      );
      final isRecent = DateTime.now().difference(lastUpdate).inMinutes < 5;
      final fallbackIcon = BitmapDescriptor.defaultMarkerWithHue(
        isRecent ? BitmapDescriptor.hueGreen : BitmapDescriptor.hueOrange,
      );

      return Marker(
        markerId: MarkerId(driverId),
        position: LatLng(location.latitude, location.longitude),
        icon:
            _vehicleMarkerIcons[VehicleMarkerIcon.keyFor(
              driver?.vehicleType,
            )] ??
            fallbackIcon,
        infoWindow: InfoWindow(
          title:
              driver?.name ??
              'Driver: ${driverId.length > 8 ? '${driverId.substring(0, 8)}...' : driverId}',
          snippet: driver != null
              ? '${driver.vehicleType} • ${DateFormat('HH:mm:ss').format(lastUpdate)}'
              : location.isTracking
              ? 'Update: ${DateFormat('HH:mm:ss').format(lastUpdate)}'
              : 'Tidak aktif',
        ),
        onTap: () {
          setState(() => _selectedDriverId = driverId);
        },
      );
    }).toSet();
  }

  void _onMapCreated(GoogleMapController controller) {
    _mapController = controller;
  }

  void _fitBoundsToMarkers(Map<String, DriverLocation> locations) {
    if (locations.isEmpty || _mapController == null) return;

    if (locations.length == 1) {
      final loc = locations.values.first;
      _mapController!.animateCamera(
        CameraUpdate.newLatLngZoom(LatLng(loc.latitude, loc.longitude), 15.0),
      );
      return;
    }

    double minLat = 90, maxLat = -90, minLng = 180, maxLng = -180;
    for (final loc in locations.values) {
      if (loc.latitude < minLat) minLat = loc.latitude;
      if (loc.latitude > maxLat) maxLat = loc.latitude;
      if (loc.longitude < minLng) minLng = loc.longitude;
      if (loc.longitude > maxLng) maxLng = loc.longitude;
    }

    _mapController!.animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(
          southwest: LatLng(minLat, minLng),
          northeast: LatLng(maxLat, maxLng),
        ),
        60.0,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final driversById = _driversById(context.watch<DriverProvider>().drivers);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Live Tracking'),
        automaticallyImplyLeading: false,
        actions: [
          Consumer<TrackingProvider>(
            builder: (context, tp, _) {
              return IconButton(
                icon: const Icon(Icons.center_focus_strong),
                tooltip: 'Pusatkan ke semua driver',
                onPressed: tp.allLocations.isNotEmpty
                    ? () => _fitBoundsToMarkers(tp.allLocations)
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
              // Map area
              Expanded(
                flex: 3,
                child: _mapError
                    ? _buildMapFallback(locations)
                    : _buildGoogleMap(locations, driversById),
              ),

              // Driver info panel
              if (locations.isNotEmpty)
                Expanded(
                  flex: 1,
                  child: _buildDriverPanel(locations, driversById),
                ),

              // Empty state overlay on map
              if (locations.isEmpty)
                Expanded(
                  flex: 1,
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.location_off,
                          size: 48,
                          color: Colors.grey[400],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Tidak ada driver aktif',
                          style: TextStyle(
                            color: Colors.grey[600],
                            fontSize: 16,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Driver yang sedang melakukan tugas akan muncul di peta',
                          style: TextStyle(
                            color: Colors.grey[500],
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildGoogleMap(
    Map<String, DriverLocation> locations,
    Map<String, Driver> driversById,
  ) {
    return GoogleMap(
      initialCameraPosition: _defaultCamera,
      onMapCreated: _onMapCreated,
      markers: _buildMarkers(locations, driversById),
      myLocationEnabled: false,
      myLocationButtonEnabled: false,
      zoomControlsEnabled: true,
      mapToolbarEnabled: false,
    );
  }

  /// Fallback when Google Maps fails (missing API key or initialization error).
  Widget _buildMapFallback(Map<String, DriverLocation> locations) {
    return Container(
      color: Colors.grey[100],
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.map_outlined, size: 64, color: Colors.grey[400]),
            const SizedBox(height: 12),
            Text(
              'Google Maps tidak tersedia',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: Colors.grey[600],
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Pastikan API key Google Maps sudah dikonfigurasi',
              style: TextStyle(fontSize: 12, color: Colors.grey[500]),
            ),
            const SizedBox(height: 16),
            if (locations.isNotEmpty)
              Text(
                '${locations.length} driver aktif',
                style: TextStyle(
                  fontSize: 14,
                  color: AppTheme.primaryColor,
                  fontWeight: FontWeight.w600,
                ),
              ),
          ],
        ),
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
              '${locations.length} Driver Aktif',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
            ),
          ),
          Expanded(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              itemCount: locations.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final driverId = locations.keys.elementAt(index);
                final location = locations[driverId]!;
                final driver = driversById[driverId];
                final lastUpdate = DateTime.fromMillisecondsSinceEpoch(
                  location.timestamp,
                );
                final isRecent =
                    DateTime.now().difference(lastUpdate).inMinutes < 5;
                final isSelected = _selectedDriverId == driverId;

                return GestureDetector(
                  onTap: () {
                    setState(() => _selectedDriverId = driverId);
                    _mapController?.animateCamera(
                      CameraUpdate.newLatLngZoom(
                        LatLng(location.latitude, location.longitude),
                        16.0,
                      ),
                    );
                  },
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
                              backgroundColor: isRecent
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
                                driver?.name ??
                                    (driverId.length > 8
                                        ? '${driverId.substring(0, 8)}...'
                                        : driverId),
                                style: const TextStyle(
                                  fontSize: 11,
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
                              fontSize: 10,
                              color: Colors.grey[700],
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        const SizedBox(height: 2),
                        Text(
                          DateFormat('HH:mm:ss').format(lastUpdate),
                          style: TextStyle(
                            fontSize: 10,
                            color: Colors.grey[600],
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
}
