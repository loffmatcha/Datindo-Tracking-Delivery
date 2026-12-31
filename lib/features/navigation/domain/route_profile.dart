/// Geoapify travel profiles that match the app's vehicle types.
///
/// Values must stay within the documented Routing API `mode` list. Unknown or
/// missing vehicle labels fall back to a passenger car, the same way the
/// shared vehicle-icon mapping falls back to a neutral car.
enum RouteProfile {
  motorcycle('motorcycle', 'Motor'),
  car('drive', 'Mobil'),
  lightTruck('light_truck', 'Van'),
  truck('truck', 'Truk');

  const RouteProfile(this.apiValue, this.label);

  final String apiValue;
  final String label;

  static RouteProfile forVehicle(String? vehicleRequired) {
    switch (vehicleRequired?.trim().toLowerCase()) {
      case 'motor':
        return RouteProfile.motorcycle;
      case 'mobil':
        return RouteProfile.car;
      case 'van':
        return RouteProfile.lightTruck;
      case 'truk':
      case 'truck':
        return RouteProfile.truck;
      default:
        return RouteProfile.car;
    }
  }
}
