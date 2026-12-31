/// How current a driver's last published location is.
///
/// There is no explicit presence/online field on `locations`; freshness is an
/// approximation derived from the server timestamp (`updated_at`) and the
/// existing ~10 second publish cadence. Missing locations are represented by
/// the absence of a marker and are therefore "unknown", not stale.
enum LocationFreshness { fresh, stale }

/// Configurable freshness window.
///
/// The publisher writes roughly every 10 seconds. A 30 second window tolerates
/// a missed write plus Realtime latency while still surfacing a driver whose
/// app has stopped publishing shortly afterwards. Do not treat a stale marker
/// as proof that the driver is offline: Realtime transport can lag as well.
class LocationFreshnessPolicy {
  final Duration freshWindow;

  const LocationFreshnessPolicy({
    this.freshWindow = const Duration(seconds: 30),
  });

  LocationFreshness stateFor(DateTime updatedAt, {DateTime? now}) {
    final reference = now ?? DateTime.now();
    final age = reference.difference(updatedAt);

    // Clock skew must never label a just-arrived location as stale.
    if (age.isNegative) return LocationFreshness.fresh;
    return age <= freshWindow
        ? LocationFreshness.fresh
        : LocationFreshness.stale;
  }

  bool isFresh(DateTime updatedAt, {DateTime? now}) {
    return stateFor(updatedAt, now: now) == LocationFreshness.fresh;
  }

  /// Human readable age used by the admin panel, based on the stored server
  /// timestamp rather than the moment the row happened to arrive.
  static String describeAge(DateTime updatedAt, {DateTime? now}) {
    final reference = now ?? DateTime.now();
    final age = reference.difference(updatedAt);
    if (age.isNegative || age.inSeconds < 60) return 'baru saja';
    if (age.inMinutes < 60) return '${age.inMinutes} mnt lalu';
    if (age.inHours < 24) return '${age.inHours} jam lalu';
    return '${age.inDays} hari lalu';
  }
}
