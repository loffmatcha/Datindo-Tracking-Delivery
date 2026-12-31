import 'package:dispatch_tracking/core/utils/vehicle_icons.dart';
import 'package:dispatch_tracking/features/drivers/domain/driver_model.dart';
import 'package:dispatch_tracking/features/tracking/domain/driver_location_model.dart';
import 'package:dispatch_tracking/features/tracking/domain/location_freshness.dart';

/// Rendering-neutral marker data for one live driver location.
class TrackingMarker {
  final String driverId;
  final double latitude;
  final double longitude;
  final String vehicleKey;
  final DateTime updatedAt;

  /// Whether the location is inside the freshness window. A stale marker is
  /// still drawn at its last known coordinates, but dimmed and labelled stale
  /// by the admin UI instead of being presented as live.
  final bool isFresh;

  const TrackingMarker({
    required this.driverId,
    required this.latitude,
    required this.longitude,
    required this.vehicleKey,
    required this.updatedAt,
    this.isFresh = true,
  });

  /// Position, icon and freshness require a native marker update. The exact
  /// timestamp is displayed by Flutter widgets, not by the marker.
  bool sameVisualAs(TrackingMarker other) {
    return driverId == other.driverId &&
        latitude == other.latitude &&
        longitude == other.longitude &&
        vehicleKey == other.vehicleKey &&
        isFresh == other.isFresh;
  }
}

/// Builds the marker set while preserving driver identity and using the shared
/// vehicle-type mapping (including its fallback for missing/unknown types).
Map<String, TrackingMarker> buildTrackingMarkers({
  required Map<String, DriverLocation> locations,
  required Map<String, Driver> driversById,
  LocationFreshnessPolicy freshnessPolicy = const LocationFreshnessPolicy(),
  DateTime? now,
}) {
  final markers = <String, TrackingMarker>{};

  for (final entry in locations.entries) {
    final driverId = entry.key;
    final location = entry.value;
    final driver = driversById[driverId];

    markers[driverId] = TrackingMarker(
      driverId: driverId,
      latitude: location.latitude,
      longitude: location.longitude,
      vehicleKey: vehicleKeyFor(driver?.vehicleType),
      updatedAt: location.updatedAt,
      isFresh: freshnessPolicy.isFresh(location.updatedAt, now: now),
    );
  }

  return markers;
}

class TrackingMarkerDiff {
  final Map<String, TrackingMarker> added;
  final Map<String, TrackingMarker> updated;
  final List<String> removed;

  const TrackingMarkerDiff({
    required this.added,
    required this.updated,
    required this.removed,
  });
}

/// Compares marker sets so realtime updates can move existing symbols instead
/// of recreating the map or duplicating markers.
TrackingMarkerDiff diffTrackingMarkers(
  Map<String, TrackingMarker> previous,
  Map<String, TrackingMarker> next,
) {
  final added = <String, TrackingMarker>{};
  final updated = <String, TrackingMarker>{};
  final removed = <String>[];

  for (final entry in next.entries) {
    final oldMarker = previous[entry.key];
    if (oldMarker == null) {
      added[entry.key] = entry.value;
    } else if (!oldMarker.sameVisualAs(entry.value)) {
      updated[entry.key] = entry.value;
    }
  }

  for (final driverId in previous.keys) {
    if (!next.containsKey(driverId)) removed.add(driverId);
  }

  return TrackingMarkerDiff(added: added, updated: updated, removed: removed);
}
