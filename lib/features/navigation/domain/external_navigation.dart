import 'package:url_launcher/url_launcher.dart';

import 'package:dispatch_tracking/core/constants/enums.dart';
import 'package:dispatch_tracking/features/tasks/domain/task_model.dart';

/// Which task location the external navigation should open.
enum ExternalNavigationTarget { pickup, destination }

/// Google Maps travel mode. Motorcycles use `two-wheeler`; all other vehicles
/// use `driving`.
enum ExternalNavigationMode {
  driving,
  twoWheeler;

  String get travelModeValue =>
      this == ExternalNavigationMode.twoWheeler ? 'two-wheeler' : 'driving';
}

enum ExternalNavigationOutcome { opened, failed, emptyDestination, ineligible }

/// Navigation is offered only while the driver still has to move.
bool isExternalNavigationEligible(TaskStatus status) {
  return status == TaskStatus.ACCEPTED ||
      status == TaskStatus.ON_THE_WAY ||
      status == TaskStatus.PICKED_UP;
}

/// The default target preserves the existing in-app rule: pickup before the
/// item is collected, destination once it has been picked up.
ExternalNavigationTarget externalNavigationTargetFor(TaskStatus status) {
  return status == TaskStatus.PICKED_UP
      ? ExternalNavigationTarget.destination
      : ExternalNavigationTarget.pickup;
}

ExternalNavigationMode externalNavigationModeForVehicle(String vehicle) {
  final normalized = vehicle.trim().toLowerCase();
  return normalized == 'motor' || normalized.startsWith('sepeda motor')
      ? ExternalNavigationMode.twoWheeler
      : ExternalNavigationMode.driving;
}

/// Returns the exact task address for the selected target, or null when the
/// task does not contain one. The other target is never substituted.
String? externalNavigationAddressFor(
  Task task,
  ExternalNavigationTarget target,
) {
  final raw = target == ExternalNavigationTarget.pickup
      ? task.pickupLocation
      : task.destinationLocation;
  final trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
}

/// Builds the official Google Maps directions URL. No API key or other secret
/// is included. [Uri.https] performs URL-safe query encoding.
String buildGoogleMapsDirectionsUrl({
  required String destinationQuery,
  required ExternalNavigationMode mode,
}) {
  final destination = destinationQuery.trim();
  if (destination.isEmpty) {
    throw ArgumentError.value(
      destinationQuery,
      'destinationQuery',
      'Destination cannot be empty',
    );
  }
  return Uri.https('www.google.com', '/maps/dir/', {
    'api': '1',
    'destination': destination,
    'travelmode': mode.travelModeValue,
  }).toString();
}

/// Validates a `lat,lng` pair supplied by a caller that already has verified
/// coordinates. Invalid input is ignored so the address is used instead.
bool isValidCoordinateQuery(String value) {
  final match = RegExp(r'^(-?\d{1,3}(?:\.\d+)?),(-?\d{1,3}(?:\.\d+)?)$')
      .firstMatch(value.trim());
  if (match == null) return false;
  final latitude = double.tryParse(match.group(1)!);
  final longitude = double.tryParse(match.group(2)!);
  if (latitude == null || longitude == null) return false;
  return latitude.abs() <= 90 && longitude.abs() <= 180;
}

typedef ExternalUrlLaunch = Future<bool> Function(Uri url, LaunchMode mode);

/// Opens Google Maps externally, preferring the installed app and falling back
/// to the default browser. Injected launcher makes the fallback testable.
class ExternalNavigationLauncher {
  ExternalNavigationLauncher({ExternalUrlLaunch? launch})
    : _launch = launch ?? _systemLaunch;

  final ExternalUrlLaunch _launch;

  static Future<bool> _systemLaunch(Uri url, LaunchMode mode) {
    return launchUrl(url, mode: mode);
  }

  /// The URL that would be opened. Returns null when the target is empty or
  /// the task status is not eligible.
  Uri? uriFor({
    required Task task,
    required ExternalNavigationTarget target,
    String? validatedDestinationCoordinates,
  }) {
    if (!isExternalNavigationEligible(task.status)) return null;
    final destination =
        validatedDestinationCoordinates != null &&
            isValidCoordinateQuery(validatedDestinationCoordinates)
        ? validatedDestinationCoordinates.trim()
        : externalNavigationAddressFor(task, target);
    if (destination == null) return null;
    return Uri.parse(
      buildGoogleMapsDirectionsUrl(
        destinationQuery: destination,
        mode: externalNavigationModeForVehicle(task.vehicleRequired),
      ),
    );
  }

  Future<ExternalNavigationOutcome> open({
    required Task task,
    required ExternalNavigationTarget target,
    String? validatedDestinationCoordinates,
  }) async {
    if (!isExternalNavigationEligible(task.status)) {
      return ExternalNavigationOutcome.ineligible;
    }
    final uri = uriFor(
      task: task,
      target: target,
      validatedDestinationCoordinates: validatedDestinationCoordinates,
    );
    if (uri == null) return ExternalNavigationOutcome.emptyDestination;

    var opened = false;
    try {
      opened = await _launch(uri, LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    }
    if (!opened) {
      try {
        opened = await _launch(uri, LaunchMode.platformDefault);
      } catch (_) {
        opened = false;
      }
    }
    return opened
        ? ExternalNavigationOutcome.opened
        : ExternalNavigationOutcome.failed;
  }
}
