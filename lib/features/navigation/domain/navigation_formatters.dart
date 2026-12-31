import 'package:dispatch_tracking/core/utils/app_time.dart';

/// Formats route distance and duration without relying on locale data.
String formatDistance(double meters) {
  if (!meters.isFinite || meters < 0) return '-';
  if (meters < 1000) return '${meters.round()} m';
  final kilometers = meters / 1000.0;
  final digits = kilometers >= 10 ? 0 : 1;
  return '${kilometers.toStringAsFixed(digits).replaceAll('.', ',')} km';
}

String formatDuration(Duration duration) {
  if (duration.inSeconds <= 0) return '-';
  final hours = duration.inHours;
  final minutes = duration.inMinutes.remainder(60);
  if (hours > 0) {
    return minutes > 0 ? '$hours j $minutes mnt' : '$hours j';
  }
  if (minutes > 0) return '$minutes mnt';
  return '${duration.inSeconds} dtk';
}

/// Indonesian clock label used for the estimated arrival.
String formatClock(DateTime time) {
  final local = AppTime.toLocal(time);
  final hour = local.hour.toString().padLeft(2, '0');
  final minute = local.minute.toString().padLeft(2, '0');
  return '$hour.$minute';
}

String formatEtaClock(DateTime now, Duration duration) {
  if (duration.inSeconds <= 0) return '-';
  return formatClock(now.add(duration));
}
