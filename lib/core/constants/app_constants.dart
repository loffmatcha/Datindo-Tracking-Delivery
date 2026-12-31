/// Application-wide constants.
class AppConstants {
  AppConstants._();

  // Firebase collections
  static const String usersCollection = 'users';
  static const String driversCollection = 'drivers';
  static const String tasksCollection = 'tasks';
  static const String taskHistoryCollection = 'taskHistory';
  static const String fcmTokensCollection = 'fcmTokens';

  // Realtime Database paths
  static const String liveLocationsPath = 'live_locations';

  // Location tracking
  static const int locationUpdateIntervalSeconds = 10;
  static const double locationDistanceFilterMeters = 10.0;

  /// How long a fix may remain the "latest" fix before an incoming fresher
  /// fix is allowed to replace it even when the incoming fix is less accurate.
  /// Prevents a fresh fused/Wi-Fi fix from overriding a better GNSS fix that
  /// is still relevant, while never pinning an old fix forever.
  static const Duration latestFixReplacementAge = Duration(seconds: 15);

  // UI
  static const double defaultPadding = 16.0;
  static const double cardBorderRadius = 12.0;

  // Task types
  static const List<String> taskTypes = [
    'Pengiriman',
    'Pengambilan',
    'Antar-Jemput',
  ];

  /// Legacy rows may still store "Penjemputan"; display the current label
  /// without rewriting historical data.
  static String displayTaskType(String raw) {
    final value = raw.trim();
    if (value.toLowerCase() == 'penjemputan') return 'Pengambilan';
    return value;
  }

  // Vehicle types
  static const List<String> vehicleTypes = ['Motor', 'Mobil', 'Van', 'Truk'];

  // Item sizes
  static const List<String> itemSizes = ['Kecil', 'Sedang', 'Besar'];
}
