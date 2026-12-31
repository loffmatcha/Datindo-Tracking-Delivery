import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:dispatch_tracking/core/config/geoapify_api.dart';
import 'package:dispatch_tracking/core/geo/geo_math.dart';
import 'package:dispatch_tracking/core/geo/geo_point.dart';
import 'package:dispatch_tracking/core/constants/enums.dart';
import 'package:dispatch_tracking/features/navigation/domain/address_query.dart';
import 'package:dispatch_tracking/features/navigation/domain/geoapify_place.dart';
import 'package:dispatch_tracking/features/navigation/domain/geocode_result.dart';
import 'package:dispatch_tracking/features/navigation/domain/navigation_gateways.dart';
import 'package:dispatch_tracking/features/navigation/domain/navigation_route.dart';
import 'package:dispatch_tracking/features/navigation/domain/navigation_target.dart';
import 'package:dispatch_tracking/features/navigation/domain/route_profile.dart';
import 'package:dispatch_tracking/features/navigation/domain/route_recalculator.dart';
import 'package:dispatch_tracking/features/navigation/domain/route_result.dart';
import 'package:dispatch_tracking/features/tasks/domain/task_model.dart';

/// Navigation state for one task.
///
/// Responsibilities are deliberately separated:
///   * geocoding turns stored free text into a validated place (or an error)
///   * routing turns a place plus the current GPS position into one polyline
///   * the recalculator decides when another routing request is justified
///   * the map screen only renders this state and owns camera follow
///
/// Position updates come from the existing Supabase Realtime driver-location
/// subscription. No new GPS stream is created here.
class NavigationController extends ChangeNotifier {
  NavigationController({
    required GeocodingGateway geocoding,
    required RoutingGateway routing,
    RouteRecalculator recalculator = const RouteRecalculator(),
    DateTime Function()? clock,
    bool? hasApiKey,
  }) : _geocoding = geocoding,
       _routing = routing,
       _recalculator = recalculator,
       _clock = clock ?? DateTime.now,
       _hasApiKey = hasApiKey ?? GeoapifyApi.hasApiKey;

  final GeocodingGateway _geocoding;
  final RoutingGateway _routing;
  final RouteRecalculator _recalculator;
  final DateTime Function() _clock;
  final bool _hasApiKey;

  Task? _task;
  RouteProfile _profile = RouteProfile.car;
  NavigationTarget _target = NavigationTarget.pickup;
  bool _targetChosenByUser = false;

  String _pickupAddress = '';
  String _destinationAddress = '';
  GeocodeResult? _pickupResult;
  GeocodeResult? _destinationResult;
  GeoapifyPlace? _pickupPlace;
  GeoapifyPlace? _destinationPlace;
  NavigationTarget? _ambiguityTarget;

  GeoPoint? _position;
  NavigationRoute? _route;
  GeoPoint? _routeOrigin;
  String? _routeTargetKey;
  String? _routeProfileKey;
  DateTime? _routeCalculatedAt;
  DateTime? _lastRouteAttemptAt;
  bool _lastRouteFailed = false;

  bool _resolving = false;
  bool _resolveQueued = false;
  bool _routingInFlight = false;
  bool _routeRequestedWhileBusy = false;
  bool _userRequestQueued = false;
  int _routeEpoch = 0;
  bool _follow = true;
  bool _disposed = false;
  String? _routeError;

  Task? get task => _task;
  RouteProfile get profile => _profile;
  NavigationTarget get target => _target;
  GeoPoint? get position => _position;
  bool get hasPosition => _position != null;
  bool get follow => _follow;

  String get pickupAddress => _pickupAddress;
  String get destinationAddress => _destinationAddress;
  GeoapifyPlace? get pickupPlace => _pickupPlace;
  GeoapifyPlace? get destinationPlace => _destinationPlace;
  GeocodeResult? get pickupResult => _pickupResult;
  GeocodeResult? get destinationResult => _destinationResult;

  GeoapifyPlace? get activePlace =>
      _target == NavigationTarget.pickup ? _pickupPlace : _destinationPlace;
  GeocodeResult? get activeResult =>
      _target == NavigationTarget.pickup ? _pickupResult : _destinationResult;
  String get activeAddress =>
      _target == NavigationTarget.pickup ? _pickupAddress : _destinationAddress;

  NavigationTarget? get ambiguityTarget => _ambiguityTarget;
  GeocodeResult? get ambiguityResult {
    switch (_ambiguityTarget) {
      case NavigationTarget.pickup:
        return _pickupResult;
      case NavigationTarget.destination:
        return _destinationResult;
      case null:
        return null;
    }
  }

  NavigationRoute? get route => _route;
  bool get isGeocoding => _resolving;
  bool get isRouting => _routingInFlight;
  bool get isLoading => _resolving || _routingInFlight;
  String? get routeError => _routeError;
  DateTime get clockNow => _clock();

  String? get pickupError => _errorFor(_pickupResult, _pickupPlace);
  String? get destinationError =>
      _errorFor(_destinationResult, _destinationPlace);

  String? get activeError =>
      _target == NavigationTarget.pickup ? pickupError : destinationError;

  static String? _errorFor(GeocodeResult? result, GeoapifyPlace? place) {
    if (result == null || place != null) return null;
    if (result.needsConfirmation) return null;
    return result.message;
  }

  /// Applies a task row from the existing TaskProvider.
  ///
  /// Only a changed address or vehicle profile invalidates the route. Repeated
  /// Realtime echoes of the same task never trigger another geocode or route.
  void updateTask(Task task) {
    if (_disposed) return;

    var addressChanged = false;
    var routeInvalidated = false;
    final previousStatus = _task?.status;
    final pickup = normalizeAddress(task.pickupLocation);
    final destination = normalizeAddress(task.destinationLocation);

    if (pickup != _pickupAddress) {
      _pickupAddress = pickup;
      _pickupResult = null;
      _pickupPlace = null;
      addressChanged = true;
      routeInvalidated = true;
    }
    if (destination != _destinationAddress) {
      _destinationAddress = destination;
      _destinationResult = null;
      _destinationPlace = null;
      addressChanged = true;
      routeInvalidated = true;
    }

    final profile = RouteProfile.forVehicle(task.vehicleRequired);
    if (profile != _profile) {
      _profile = profile;
      routeInvalidated = true;
    }

    _task = task;

    if (previousStatus == null) {
      final defaultTarget = task.status == TaskStatus.PICKED_UP
          ? NavigationTarget.destination
          : NavigationTarget.pickup;
      if (_target != defaultTarget) {
        _target = defaultTarget;
        routeInvalidated = true;
      }
    } else if (previousStatus != task.status &&
        task.status == TaskStatus.PICKED_UP &&
        _target == NavigationTarget.pickup &&
        !_targetChosenByUser) {
      _target = NavigationTarget.destination;
      routeInvalidated = true;
    }

    if (routeInvalidated) _resetRoute();
    _safeNotify();

    if (addressChanged || _pickupResult == null || _destinationResult == null) {
      unawaited(_resolveAddresses());
    } else if (routeInvalidated) {
      unawaited(_maybeCalculateRoute());
    }
  }

  Future<void> _resolveAddresses({bool force = false}) async {
    if (_disposed) return;
    if (_resolving) {
      _resolveQueued = true;
      return;
    }

    if (!_hasApiKey) {
      _pickupResult ??= GeocodeResult.notConfigured();
      _destinationResult ??= GeocodeResult.notConfigured();
      _syncAmbiguity();
      _safeNotify();
      return;
    }

    final requestedPickup = _pickupAddress;
    final requestedDestination = _destinationAddress;
    _resolving = true;
    _safeNotify();

    final results = await Future.wait<GeocodeResult>([
      _guardedGeocode(requestedPickup, force),
      _guardedGeocode(requestedDestination, force),
    ]);

    if (_disposed) return;

    _resolving = false;
    if (requestedPickup != _pickupAddress ||
        requestedDestination != _destinationAddress) {
      // The task changed while the request was in flight. Discard the stale
      // answer and resolve the new addresses instead of showing an old point.
      _resolveQueued = false;
      _safeNotify();
      unawaited(_resolveAddresses(force: force));
      return;
    }

    _applyPickup(results[0]);
    _applyDestination(results[1]);
    _syncAmbiguity();
    _safeNotify();

    if (_resolveQueued) {
      _resolveQueued = false;
      unawaited(_resolveAddresses(force: force));
      return;
    }
    await _maybeCalculateRoute();
  }

  Future<GeocodeResult> _guardedGeocode(String address, bool force) async {
    try {
      return await _geocoding.geocode(address, forceRefresh: force);
    } catch (_) {
      return GeocodeResult.networkError();
    }
  }

  void _applyPickup(GeocodeResult result) {
    _pickupResult = result;
    _pickupPlace = result.hasUsablePlace ? result.place : null;
  }

  void _applyDestination(GeocodeResult result) {
    _destinationResult = result;
    _destinationPlace = result.hasUsablePlace ? result.place : null;
  }

  void _syncAmbiguity() {
    if (_pickupPlace == null && _pickupResult?.needsConfirmation == true) {
      _ambiguityTarget = NavigationTarget.pickup;
    } else if (_destinationPlace == null &&
        _destinationResult?.needsConfirmation == true) {
      _ambiguityTarget = NavigationTarget.destination;
    } else {
      _ambiguityTarget = null;
    }
  }

  /// Confirms the candidate selected by the driver in the ambiguity dialog.
  void confirmAmbiguity(GeoapifyPlace place) {
    if (_disposed) return;
    switch (_ambiguityTarget) {
      case NavigationTarget.pickup:
        _pickupPlace = place;
        break;
      case NavigationTarget.destination:
        _destinationPlace = place;
        break;
      case null:
        return;
    }
    _syncAmbiguity();
    _safeNotify();
    unawaited(_maybeCalculateRoute());
  }

  /// Dismisses the ambiguity dialog without using a coordinate.
  void rejectAmbiguity() {
    if (_disposed || _ambiguityTarget == null) return;
    const message =
        'Lokasi belum dipastikan. Perbaiki alamat pada tugas atau coba lagi.';
    switch (_ambiguityTarget) {
      case NavigationTarget.pickup:
        _pickupResult = GeocodeResult.notFound(message);
        _pickupPlace = null;
        break;
      case NavigationTarget.destination:
        _destinationResult = GeocodeResult.notFound(message);
        _destinationPlace = null;
        break;
      case null:
        return;
    }
    _syncAmbiguity();
    _safeNotify();
  }

  /// Retries both endpoints. The cache is bypassed so a corrected network
  /// condition can actually produce a new answer.
  Future<void> retryGeocoding() async {
    if (_disposed) return;
    _pickupResult = null;
    _destinationResult = null;
    _pickupPlace = null;
    _destinationPlace = null;
    _ambiguityTarget = null;
    _routeError = null;
    _resetRoute();
    _safeNotify();
    await _resolveAddresses(force: true);
  }

  /// Applies one Realtime position. Invalid coordinates are ignored.
  void updatePosition(GeoPoint position) {
    if (_disposed || !position.isValid) return;

    final previous = _position;
    if (previous != null && distanceMeters(previous, position) < 2.0) {
      return;
    }

    _position = position;
    _safeNotify();
    unawaited(_maybeCalculateRoute());
  }

  void setTarget(NavigationTarget target) {
    if (_disposed || _target == target) return;
    _target = target;
    _targetChosenByUser = true;
    _routeError = null;
    _resetRoute();
    _safeNotify();
    unawaited(_maybeCalculateRoute());
  }

  Future<void> requestRouteRecalculation() async {
    if (_disposed) return;
    await _maybeCalculateRoute(userRequested: true);
  }

  void setFollow(bool value) {
    if (_disposed || _follow == value) return;
    _follow = value;
    _safeNotify();
  }

  /// Called when MapLibre reports a user gesture. Manual exploration must not
  /// be fought by the next GPS update.
  void onUserMapGesture() {
    setFollow(false);
  }

  Future<void> _maybeCalculateRoute({bool userRequested = false}) async {
    if (_disposed) return;
    if (_routingInFlight) {
      _routeRequestedWhileBusy = true;
      _userRequestQueued = _userRequestQueued || userRequested;
      return;
    }

    final origin = _position;
    final place = activePlace;
    if (origin == null) {
      if (userRequested && _position == null) {
        _routeError = 'Lokasi driver belum tersedia. Tunggu sinyal GPS.';
        _safeNotify();
      }
      return;
    }
    if (place == null) return;

    final targetKey =
        '${_target.name}:${place.point.latitude},'
        '${place.point.longitude}';
    final decision = _recalculator.evaluate(
      currentOrigin: origin,
      routeOrigin: _routeOrigin,
      targetKey: targetKey,
      routeTargetKey: _routeTargetKey,
      profileKey: _profile.apiValue,
      routeProfileKey: _routeProfileKey,
      routePoints: _route?.points,
      lastCalculatedAt: _routeCalculatedAt,
      now: _clock(),
      userRequested: userRequested,
    );

    if (!decision.shouldRecalculate) return;

    // A failed first route must not turn every 10 s position echo into a new
    // request. Target changes and explicit requests still bypass this.
    final lastAttempt = _lastRouteAttemptAt;
    if (!userRequested &&
        _lastRouteFailed &&
        decision.reason == RouteRecalcReason.initial &&
        lastAttempt != null &&
        _clock().difference(lastAttempt) < _recalculator.minimumInterval) {
      return;
    }

    await _calculateRoute(origin: origin, destination: place.point);
  }

  Future<void> _calculateRoute({
    required GeoPoint origin,
    required GeoPoint destination,
  }) async {
    final requestedProfile = _profile;
    final requestedTargetKey =
        '${_target.name}:${destination.latitude},'
        '${destination.longitude}';
    final requestedEpoch = _routeEpoch;
    _lastRouteAttemptAt = _clock();

    _routingInFlight = true;
    _routeError = null;
    _safeNotify();

    RouteResult result;
    try {
      result = await _routing.route(
        origin: origin,
        destination: destination,
        profile: requestedProfile,
      );
    } catch (_) {
      result = RouteResult.networkError();
    }

    if (_disposed) return;

    _routingInFlight = false;
    if (requestedEpoch != _routeEpoch) {
      // Target or address changed while this request was in flight. Never let
      // the old answer replace the route for the new state.
      _safeNotify();
      _drainQueuedRouteRequest();
      return;
    }

    if (result.isSuccess) {
      _route = result.route;
      _routeOrigin = origin;
      _routeTargetKey = requestedTargetKey;
      _routeProfileKey = requestedProfile.apiValue;
      _routeCalculatedAt = _clock();
      _routeError = null;
      _lastRouteFailed = false;
    } else {
      // Throttle automatic deviation retries as well, without discarding the
      // route the driver is still following.
      _routeCalculatedAt = _clock();
      _routeError = result.message ?? 'Rute tidak dapat dihitung.';
      _lastRouteFailed = true;
    }
    _safeNotify();
    _drainQueuedRouteRequest();
  }

  void _drainQueuedRouteRequest() {
    if (!_routeRequestedWhileBusy || _disposed) return;
    _routeRequestedWhileBusy = false;
    final userRequested = _userRequestQueued;
    _userRequestQueued = false;
    unawaited(_maybeCalculateRoute(userRequested: userRequested));
  }

  void _resetRoute() {
    _routeEpoch++;
    _route = null;
    _routeOrigin = null;
    _routeTargetKey = null;
    _routeProfileKey = null;
    _routeCalculatedAt = null;
    _lastRouteFailed = false;
  }

  void _safeNotify() {
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
