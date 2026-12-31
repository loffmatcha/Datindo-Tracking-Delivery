import 'package:intl/intl.dart';

/// One place for timezone-safe date/time handling.
///
/// Policy:
/// - Supabase `timestamptz` values are instants and are displayed in the
///   device's current local timezone.
/// - Client timestamps written to `timestamptz` are serialized as UTC.
/// - Local wall-clock values captured on the device (camera shutter, EXIF
///   original time) are displayed as recorded, never shifted.
///
/// [toLocal] is idempotent: a value that is already local is returned
/// unchanged, so calling it more than once never double-converts.
class AppTime {
  AppTime._();

  static DateTime toLocal(DateTime value) {
    return value.isUtc ? value.toLocal() : value;
  }

  /// Formats an instant in the device's current local timezone.
  /// Indonesian month/day names when locale data is initialised (see main),
  /// falling back to the default locale instead of throwing.
  static String _fmt(String pattern, DateTime value) {
    try {
      return DateFormat(pattern, 'id_ID').format(value);
    } catch (_) {
      return DateFormat(pattern).format(value);
    }
  }

  static String format(DateTime value, String pattern) {
    return _fmt(pattern, toLocal(value));
  }

  /// Formats a device wall-clock value (camera/EXIF) without timezone math.
  static String formatWallClock(DateTime value, String pattern) {
    return _fmt(pattern, value);
  }

  /// Serializes an instant for a Supabase `timestamptz` column.
  static String toUtcIso(DateTime value) {
    return value.toUtc().toIso8601String();
  }

  /// Current instant serialized for a Supabase `timestamptz` write.
  static String nowUtcIso() => toUtcIso(DateTime.now());
}
