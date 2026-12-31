import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart' as ph;

/// User-facing permission state shared by the onboarding screen.
enum AppPermissionState {
  granted,
  denied,
  permanentlyDenied,
  unavailable,
}

class AppPermissionSnapshot {
  const AppPermissionSnapshot({
    required this.notification,
    required this.camera,
    required this.location,
    required this.locationServiceEnabled,
  });

  final AppPermissionState notification;
  final AppPermissionState camera;
  final AppPermissionState location;
  final bool locationServiceEnabled;

  static bool _ready(AppPermissionState state) =>
      state == AppPermissionState.granted ||
      state == AppPermissionState.unavailable;

  /// True when nothing is left for the user to grant on this device.
  bool get isReady =>
      _ready(notification) &&
      _ready(camera) &&
      _ready(location) &&
      (location == AppPermissionState.unavailable || locationServiceEnabled);

  bool get hasPermanentlyDenied =>
      notification == AppPermissionState.permanentlyDenied ||
      camera == AppPermissionState.permanentlyDenied ||
      location == AppPermissionState.permanentlyDenied;
}

/// Thin wrapper over Android/iOS runtime permissions used by onboarding.
///
/// Location uses geolocator (same stack as tracking); notifications and
/// camera use permission_handler. Web/unsupported cases resolve to
/// [AppPermissionState.unavailable] so the UI never crashes there.
class PermissionService {
  PermissionService._();

  static bool get _isWeb => kIsWeb;

  static bool get _isIOS =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  static Future<AppPermissionSnapshot> checkAll() async {
    final notification = await _checkNotification();
    final camera = await _checkCamera();
    final (location, locationEnabled) = await _checkLocation();
    return AppPermissionSnapshot(
      notification: notification,
      camera: camera,
      location: location,
      locationServiceEnabled: locationEnabled,
    );
  }

  static Future<AppPermissionState> requestNotifications() async {
    if (_isWeb) return AppPermissionState.unavailable;
    try {
      if (_isIOS) {
        final settings = await FirebaseMessaging.instance.requestPermission(
          alert: true,
          badge: true,
          sound: true,
        );
        return _fromFirebase(settings.authorizationStatus);
      }
      return _fromHandler(await ph.Permission.notification.request());
    } catch (_) {
      return AppPermissionState.denied;
    }
  }

  static Future<AppPermissionState> requestCamera() async {
    if (_isWeb) return AppPermissionState.unavailable;
    try {
      return _fromHandler(await ph.Permission.camera.request());
    } catch (_) {
      return AppPermissionState.denied;
    }
  }

  static Future<AppPermissionState> requestLocation() async {
    if (_isWeb) return AppPermissionState.unavailable;
    try {
      final permission = await Geolocator.requestPermission();
      return _fromGeolocator(permission);
    } catch (_) {
      return AppPermissionState.denied;
    }
  }

  static Future<bool> openAppSettings() async {
    try {
      return await ph.openAppSettings();
    } catch (_) {
      return false;
    }
  }

  static Future<bool> openLocationSettings() async {
    try {
      return await Geolocator.openLocationSettings();
    } catch (_) {
      return false;
    }
  }

  static Future<AppPermissionState> _checkNotification() async {
    if (_isWeb) return AppPermissionState.unavailable;
    try {
      if (_isIOS) {
        final settings = await FirebaseMessaging.instance
            .getNotificationSettings();
        return _fromFirebase(settings.authorizationStatus);
      }
      return _fromHandler(await ph.Permission.notification.status);
    } catch (_) {
      return AppPermissionState.denied;
    }
  }

  static Future<AppPermissionState> _checkCamera() async {
    if (_isWeb) return AppPermissionState.unavailable;
    try {
      return _fromHandler(await ph.Permission.camera.status);
    } catch (_) {
      return AppPermissionState.denied;
    }
  }

  static Future<(AppPermissionState, bool)> _checkLocation() async {
    if (_isWeb) return (AppPermissionState.unavailable, true);
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      final permission = await Geolocator.checkPermission();
      return (_fromGeolocator(permission), enabled);
    } catch (_) {
      return (AppPermissionState.denied, false);
    }
  }

  static AppPermissionState _fromHandler(ph.PermissionStatus status) {
    if (status.isGranted || status.isLimited) {
      return AppPermissionState.granted;
    }
    if (status.isPermanentlyDenied) {
      return AppPermissionState.permanentlyDenied;
    }
    return AppPermissionState.denied;
  }

  static AppPermissionState _fromFirebase(AuthorizationStatus status) {
    switch (status) {
      case AuthorizationStatus.authorized:
      case AuthorizationStatus.provisional:
        return AppPermissionState.granted;
      case AuthorizationStatus.denied:
      case AuthorizationStatus.notDetermined:
        return AppPermissionState.denied;
    }
  }

  static AppPermissionState _fromGeolocator(LocationPermission permission) {
    switch (permission) {
      case LocationPermission.always:
      case LocationPermission.whileInUse:
        return AppPermissionState.granted;
      case LocationPermission.deniedForever:
        return AppPermissionState.permanentlyDenied;
      case LocationPermission.denied:
      case LocationPermission.unableToDetermine:
        return AppPermissionState.denied;
    }
  }
}
