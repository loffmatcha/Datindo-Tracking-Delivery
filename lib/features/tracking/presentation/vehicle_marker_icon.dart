import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:dispatch_tracking/core/utils/vehicle_icons.dart';

/// Renders the shared vehicle icon into a Google Maps marker bitmap.
class VehicleMarkerIcon {
  VehicleMarkerIcon._();

  static final Map<String, BitmapDescriptor> _cache = {};

  static Future<BitmapDescriptor> forType(String? vehicleType) async {
    final key = keyFor(vehicleType);
    final cached = _cache[key];
    if (cached != null) return cached;

    const size = 64.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final center = const Offset(size / 2, size / 2);

    canvas.drawCircle(
      center,
      size / 2,
      Paint()..color = const Color(0xFF1565C0),
    );

    final icon = vehicleIconFor(vehicleType);
    final painter = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
          fontSize: 36,
          fontFamily: icon.fontFamily,
          package: icon.fontPackage,
          color: Colors.white,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    painter.paint(
      canvas,
      Offset((size - painter.width) / 2, (size - painter.height) / 2),
    );

    final image = await recorder.endRecording().toImage(
      size.toInt(),
      size.toInt(),
    );
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final descriptor = BitmapDescriptor.bytes(
      data!.buffer.asUint8List(),
      width: size,
      height: size,
    );
    _cache[key] = descriptor;
    return descriptor;
  }

  static String keyFor(String? vehicleType) =>
      vehicleType?.trim().toLowerCase() ?? '';
}
