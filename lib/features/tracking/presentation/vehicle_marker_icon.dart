import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:dispatch_tracking/core/utils/vehicle_icons.dart';

/// Renders the shared vehicle icon into a PNG used by MapLibre symbols.
class VehicleMarkerIcon {
  VehicleMarkerIcon._();

  static const String _imagePrefix = 'vehicle-marker-';

  static final Map<String, Uint8List> _cache = {};

  static String keyFor(String? vehicleType) => vehicleKeyFor(vehicleType);

  static String imageNameForType(String? vehicleType) =>
      imageNameForKey(keyFor(vehicleType));

  static String imageNameForKey(String vehicleKey) =>
      '$_imagePrefix$vehicleKey';

  static Future<Uint8List> bytesForType(String? vehicleType) async {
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
    image.dispose();
    final bytes = data!.buffer.asUint8List();
    _cache[key] = bytes;
    return bytes;
  }
}
