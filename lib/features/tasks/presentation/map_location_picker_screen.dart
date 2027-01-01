import 'dart:async';

import 'package:flutter/material.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import 'package:dispatch_tracking/app/theme/app_theme.dart';
import 'package:dispatch_tracking/core/config/map_config.dart';
import 'package:dispatch_tracking/features/evidence/data/reverse_geocoder.dart';

class PickedMapLocation {
  const PickedMapLocation({
    required this.latitude,
    required this.longitude,
    required this.address,
  });

  final double latitude;
  final double longitude;
  final String address;
}

/// Full-screen map picker: tap the map to drop a pin, the address is filled
/// automatically from the coordinate and can still be edited before use.
class MapLocationPickerScreen extends StatefulWidget {
  const MapLocationPickerScreen({
    super.key,
    required this.title,
    required this.initialAddress,
    this.initialLatitude,
    this.initialLongitude,
  });

  final String title;
  final String initialAddress;
  final double? initialLatitude;
  final double? initialLongitude;

  @override
  State<MapLocationPickerScreen> createState() =>
      _MapLocationPickerScreenState();
}

class _MapLocationPickerScreenState extends State<MapLocationPickerScreen> {
  final TextEditingController _addressController = TextEditingController();
  final GeoapifyReverseGeocoder _geocoder = GeoapifyReverseGeocoder();

  MapLibreMapController? _mapController;
  Circle? _marker;
  LatLng? _picked;
  bool _loadingAddress = false;
  bool _styleLoaded = false;
  int _requestGeneration = 0;

  @override
  void initState() {
    super.initState();
    _addressController.text = widget.initialAddress;
    if (widget.initialLatitude != null && widget.initialLongitude != null) {
      _picked = LatLng(widget.initialLatitude!, widget.initialLongitude!);
    }
  }

  @override
  void dispose() {
    _addressController.dispose();
    super.dispose();
  }

  Future<void> _onMapCreated(MapLibreMapController controller) async {
    _mapController = controller;
    if (_picked != null) {
      await _placeMarker(_picked!);
    }
  }

  Future<void> _onStyleLoaded() async {
    _styleLoaded = true;
    if (_picked != null) {
      await _placeMarker(_picked!);
    }
  }

  Future<void> _placeMarker(LatLng point) async {
    final controller = _mapController;
    if (controller == null || !_styleLoaded) return;
    try {
      final old = _marker;
      if (old != null) await controller.removeCircle(old);
      _marker = await controller.addCircle(
        CircleOptions(
          geometry: point,
          circleRadius: 9,
          circleColor: '#B85600',
          circleStrokeWidth: 3,
          circleStrokeColor: '#FFFFFF',
        ),
      );
    } catch (_) {
      // Marker is visual only; the selected coordinate is still kept.
    }
  }

  Future<void> _onMapClick(LatLng point) async {
    setState(() {
      _picked = point;
      _loadingAddress = true;
    });
    await _placeMarker(point);

    final generation = ++_requestGeneration;
    String? resolved;
    try {
      resolved = await _geocoder.reverse(point.latitude, point.longitude);
    } catch (_) {
      resolved = null;
    }
    if (!mounted || generation != _requestGeneration) return;
    setState(() {
      _loadingAddress = false;
      if (resolved != null && resolved.trim().isNotEmpty) {
        _addressController.text = resolved.trim();
      }
    });
  }

  void _useLocation() {
    final picked = _picked;
    if (picked == null) return;
    Navigator.of(context).pop(
      PickedMapLocation(
        latitude: picked.latitude,
        longitude: picked.longitude,
        address: _addressController.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final styleUrl = MapConfig.styleUrl;
    final initial = _picked ??
        const LatLng(
          MapConfig.defaultLatitude,
          MapConfig.defaultLongitude,
        );
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: Column(
        children: [
          Expanded(
            child: styleUrl == null
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'Peta belum tersedia: GEOAPIFY_API_KEY belum diatur.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                : Stack(
                    children: [
                      Positioned.fill(
                        child: MapLibreMap(
                          styleString: styleUrl,
                          initialCameraPosition: CameraPosition(
                            target: initial,
                            zoom: 16.0,
                          ),
                          onMapCreated: _onMapCreated,
                          onStyleLoadedCallback: _onStyleLoaded,
                          onMapClick: (_, point) => unawaited(_onMapClick(point)),
                          myLocationEnabled: false,
                          compassEnabled: true,
                          attributionEnabled: true,
                          attributionButtonPosition:
                              AttributionButtonPosition.bottomRight,
                          foregroundLoadColor: Colors.grey.shade100,
                        ),
                      ),
                      Positioned(
                        left: 12,
                        right: 12,
                        top: 12,
                        child: Card(
                          margin: EdgeInsets.zero,
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.touch_app_outlined,
                                  size: 20,
                                  color: AppTheme.primaryColor,
                                ),
                                const SizedBox(width: 8),
                                const Expanded(
                                  child: Text(
                                    'Ketuk peta untuk memilih titik lokasi.',
                                    style: TextStyle(fontSize: AppTheme.typeMeta),
                                  ),
                                ),
                                if (_loadingAddress)
                                  const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: _addressController,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Alamat',
                      helperText: 'Terisi otomatis dari titik peta, masih bisa diedit.',
                      prefixIcon: Icon(Icons.location_on_outlined),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _picked == null
                        ? 'Belum ada titik dipilih.'
                        : '${_picked!.latitude.toStringAsFixed(6)}, '
                              '${_picked!.longitude.toStringAsFixed(6)}',
                    style: TextStyle(fontSize: 12, color: AppTheme.textMuted),
                  ),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: _picked == null ? null : _useLocation,
                    icon: const Icon(Icons.check),
                    label: const Text('Gunakan Lokasi Ini'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(50),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
