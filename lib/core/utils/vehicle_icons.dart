import 'package:flutter/material.dart';

/// Canonical, case-insensitive key for a stored vehicle type.
///
/// Stored values stay user-facing labels ("Motor", "Mobil", ...). Unknown or
/// missing values use the neutral fallback key so old records still render.
String vehicleKeyFor(String? vehicleType) {
  switch (vehicleType?.trim().toLowerCase()) {
    case 'motor':
      return 'motor';
    case 'mobil':
      return 'mobil';
    case 'van':
      return 'van';
    case 'truk':
      return 'truk';
    default:
      return 'fallback';
  }
}

/// Central, case-insensitive vehicle icon mapping.
///
/// Stored values stay user-facing labels ("Motor", "Mobil", ...). Unknown or
/// missing values fall back to a neutral car icon so old records still render.
IconData vehicleIconFor(String? vehicleType) {
  switch (vehicleKeyFor(vehicleType)) {
    case 'motor':
      return Icons.two_wheeler;
    case 'mobil':
      return Icons.directions_car;
    case 'van':
      return Icons.airport_shuttle;
    case 'truk':
      return Icons.local_shipping;
    default:
      return Icons.directions_car;
  }
}
