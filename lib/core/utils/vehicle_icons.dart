import 'package:flutter/material.dart';

/// Central, case-insensitive vehicle icon mapping.
///
/// Stored values stay user-facing labels ("Motor", "Mobil", ...). Unknown or
/// missing values fall back to a neutral car icon so old records still render.
IconData vehicleIconFor(String? vehicleType) {
  switch (vehicleType?.trim().toLowerCase()) {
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
