/// Lifecycle state of the single driver GPS publisher.
///
/// UI should treat [permissionDenied], [permissionDeniedForever] and
/// [locationDisabled] as recoverable states with a clear action, never as a
/// reason to fabricate a location.
enum LocationTrackingState {
  stopped,
  requestingPermission,
  starting,
  tracking,
  permissionDenied,
  permissionDeniedForever,
  locationDisabled,
  serviceError,
  stopping,
}

extension LocationTrackingStateX on LocationTrackingState {
  bool get isRunning =>
      this == LocationTrackingState.starting ||
      this == LocationTrackingState.tracking ||
      this == LocationTrackingState.serviceError;

  bool get needsPermissionAction =>
      this == LocationTrackingState.permissionDenied ||
      this == LocationTrackingState.permissionDeniedForever;

  bool get needsLocationServiceAction =>
      this == LocationTrackingState.locationDisabled;
}
