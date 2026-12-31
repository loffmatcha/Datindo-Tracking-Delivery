import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Handles FCM messages that arrive while the app is terminated or in the
/// background. Must be a top-level function and is registered in `main()`.
///
/// A `notification` payload is rendered by the system tray automatically, so
/// this handler only needs to record receipt — it must not touch the UI.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  if (kDebugMode) {
    debugPrint(
      'Background FCM message: ${message.messageId} '
      'type=${message.data['type']} taskId=${message.data['taskId']}',
    );
  }
}

/// FCM notification service: token management and notification display.
///
/// Delivery path (see supabase/functions/send-fcm-notification):
///   task change → database webhook (pg_net) → edge function → FCM → device
///
/// The app never sends a push itself, and nothing here is on the critical path
/// of a task mutation. A failure in this service cannot make a committed task
/// update look like it failed.
class NotificationService {
  final FirebaseMessaging _messaging;
  final SupabaseClient _supabase;
  final FlutterLocalNotificationsPlugin _localNotifications;

  /// Must match the channel the edge function targets and the
  /// `default_notification_channel_id` in AndroidManifest.xml. If these three
  /// disagree, Android silently drops the notification.
  static const String channelId = 'dispatch_tracking';
  static const String channelName = 'Dispatch & Tracking';
  static const String channelDescription =
      'Notifikasi penugasan dan perubahan status tugas';

  static const AndroidNotificationChannel _channel = AndroidNotificationChannel(
    channelId,
    channelName,
    description: channelDescription,
    importance: Importance.high,
  );

  bool _initialized = false;

  /// Recently shown foreground pushes, to drop exact duplicates (the backend
  /// can fire the same push twice for one task change).
  final Map<String, DateTime> _recentPushes = {};
  static const Duration _dedupeWindow = Duration(seconds: 20);
  StreamSubscription<String>? _tokenRefreshSubscription;
  StreamSubscription<RemoteMessage>? _foregroundSubscription;

  /// Foreground messages, for UI that wants to react in-app as well.
  final StreamController<RemoteMessage> _foregroundController =
      StreamController<RemoteMessage>.broadcast();

  NotificationService({
    FirebaseMessaging? messaging,
    SupabaseClient? supabase,
    FlutterLocalNotificationsPlugin? localNotifications,
  })  : _messaging = messaging ?? FirebaseMessaging.instance,
        _supabase = supabase ?? Supabase.instance.client,
        _localNotifications =
            localNotifications ?? FlutterLocalNotificationsPlugin();

  /// Initialize FCM, register the notification channel and save the token.
  ///
  /// Every step is individually guarded: a device that denies the notification
  /// permission must still be able to use the app.
  Future<void> initialize(String userId) async {
    if (_initialized) return;
    _initialized = true;

    await _initLocalNotifications();

    try {
      await _messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
    } catch (e) {
      _log('requestPermission', e);
    }

    try {
      final token = await _messaging.getToken();
      if (token != null) {
        await _saveToken(userId, token);
      }
    } catch (e) {
      _log('getToken', e);
    }

    await _tokenRefreshSubscription?.cancel();
    _tokenRefreshSubscription = _messaging.onTokenRefresh.listen(
      (newToken) => _saveToken(userId, newToken),
      onError: (e) => _log('onTokenRefresh', e),
    );

    await _foregroundSubscription?.cancel();
    _foregroundSubscription = FirebaseMessaging.onMessage.listen(
      _handleForegroundMessage,
      onError: (e) => _log('onMessage', e),
    );
  }

  Future<void> _initLocalNotifications() async {
    try {
      const initSettings = InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(),
      );

      await _localNotifications.initialize(settings: initSettings);

      // Creates the channel so a notification addressed to it is displayed
      // rather than dropped.
      await _localNotifications
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.createNotificationChannel(_channel);
    } catch (e) {
      _log('initLocalNotifications', e);
    }
  }

  /// Save FCM token to Supabase. A driver may only write their own fcm_token
  /// (enforced by the `check_user_update` trigger).
  Future<void> _saveToken(String userId, String token) async {
    try {
      await _supabase.from('users').update({'fcm_token': token}).eq('id', userId);
    } catch (e) {
      _log('saveToken', e);
    }
  }

  /// Remove FCM token on logout so a signed-out device stops receiving pushes.
  Future<void> removeToken(String userId) async {
    try {
      await _supabase.from('users').update({'fcm_token': null}).eq('id', userId);
    } catch (e) {
      _log('removeToken', e);
    }
    try {
      await _messaging.deleteToken();
    } catch (e) {
      _log('deleteToken', e);
    }
  }

  /// Android does not display a notification while the app is in the
  /// foreground — the message arrives on `onMessage` and it is up to the app to
  /// surface it. Without this, a driver staring at the app would never see the
  /// "Tugas Baru" push that the webhook just delivered.
  Future<void> _handleForegroundMessage(RemoteMessage message) async {
    if (!_foregroundController.isClosed) {
      _foregroundController.add(message);
    }

    final notification = message.notification;
    if (notification == null) return;

    // Same task + type + text within a few seconds is one event, not two.
    final key = [
      message.data['taskId'],
      message.data['type'],
      notification.title,
      notification.body,
    ].join('|');
    final now = DateTime.now();
    _recentPushes.removeWhere((_, t) => now.difference(t) > _dedupeWindow);
    if (_recentPushes.containsKey(key)) return;
    _recentPushes[key] = now;

    try {
      await _localNotifications.show(
        // Stable id: even if two copies slip through, the second REPLACES the
        // first in the tray instead of stacking beside it.
        id: key.hashCode & 0x7fffffff,
        title: notification.title,
        body: notification.body,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            channelId,
            channelName,
            channelDescription: channelDescription,
            importance: Importance.high,
            priority: Priority.high,
            icon: '@mipmap/ic_launcher',
          ),
          iOS: DarwinNotificationDetails(),
        ),
        payload: message.data['taskId']?.toString(),
      );
    } catch (e) {
      _log('showForeground', e);
    }
  }

  /// Foreground messages, for in-app reactions.
  Stream<RemoteMessage> get onForegroundMessage => _foregroundController.stream;

  /// Taps on a notification while the app was backgrounded.
  Stream<RemoteMessage> get onMessageOpenedApp =>
      FirebaseMessaging.onMessageOpenedApp;

  /// The notification that launched the app from a terminated state, if any.
  Future<RemoteMessage?> getInitialMessage() => _messaging.getInitialMessage();

  /// Releases stream subscriptions. Called when the owning provider is
  /// disposed so a hot reload does not stack duplicate listeners.
  Future<void> dispose() async {
    await _tokenRefreshSubscription?.cancel();
    await _foregroundSubscription?.cancel();
    await _foregroundController.close();
    _initialized = false;
  }

  static void _log(String scope, Object error) {
    if (kDebugMode) {
      debugPrint('NotificationService.$scope error (non-fatal): $error');
    }
  }
}
