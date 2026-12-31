import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:dispatch_tracking/core/constants/enums.dart';
import 'package:dispatch_tracking/core/errors/result.dart';
import 'package:dispatch_tracking/core/services/location_service.dart';
import 'package:dispatch_tracking/core/services/location_tracking_state.dart';
import 'package:dispatch_tracking/core/services/notification_service.dart';
import 'package:dispatch_tracking/features/auth/data/auth_repository.dart';
import 'package:dispatch_tracking/features/auth/domain/user_model.dart';
import 'package:dispatch_tracking/features/auth/presentation/auth_provider.dart';
import 'package:dispatch_tracking/features/tracking/data/tracking_repository.dart';
import 'package:dispatch_tracking/features/tracking/domain/driver_location_model.dart';
import 'package:dispatch_tracking/features/tracking/presentation/tracking_provider.dart';

AppUser _user(String id) {
  return AppUser(
    id: id,
    name: 'User $id',
    email: '$id@example.test',
    phone: '',
    role: UserRole.DRIVER,
    createdAt: DateTime(2026, 1, 1),
    updatedAt: DateTime(2026, 1, 1),
  );
}

class _FakeTrackingRepository implements TrackingRepository {
  @override
  Future<void> updateLocation({
    required String driverId,
    required double latitude,
    required double longitude,
  }) async {}

  @override
  Future<void> stopTracking(String driverId) async {}

  @override
  Future<DriverLocation?> getDriverLocation(String driverId) async => null;

  @override
  Stream<DriverLocation?> getDriverLocationStream(String driverId) =>
      const Stream.empty();

  @override
  Future<Map<String, DriverLocation>> getAllLocations() async => {};

  @override
  Stream<Map<String, DriverLocation>> getAllLocationsStream() =>
      const Stream.empty();
}

class _FakeLocationService extends LocationService {
  _FakeLocationService(TrackingRepository repository)
    : super(trackingRepository: repository);

  int startCalls = 0;
  int stopCalls = 0;
  final List<String> startedDrivers = [];
  LocationTrackingState stateOverride = LocationTrackingState.stopped;

  @override
  LocationTrackingState get state => stateOverride;

  @override
  bool get isTracking => stateOverride == LocationTrackingState.tracking;

  @override
  Future<bool> startTracking(String driverId) async {
    startCalls++;
    startedDrivers.add(driverId);
    stateOverride = LocationTrackingState.tracking;
    return true;
  }

  @override
  Future<void> stopTracking() async {
    stopCalls++;
    stateOverride = LocationTrackingState.stopped;
  }

  @override
  void dispose() {}
}

/// Auth repository whose signOut is held open by [signOutGate] so the test can
/// observe the provider's state in the middle of the sign-out operation.
class _FakeAuthRepository implements AuthRepository {
  _FakeAuthRepository(this.user);

  AppUser user;
  Completer<void>? signOutGate;

  @override
  User? get currentFirebaseUser => null;

  @override
  Stream<User?> get authStateChanges => const Stream<User?>.empty();

  @override
  Future<Result<AppUser>> signIn(String email, String password) async =>
      Result.success(user);

  @override
  Future<Result<void>> signOut() async {
    final gate = signOutGate;
    if (gate != null) await gate.future;
    return Result.success(null);
  }

  @override
  Future<Result<AppUser>> getCurrentUserProfile() async => Result.success(user);

  @override
  Future<Result<void>> createUserProfile(AppUser user) async =>
      Result.success(null);

  @override
  Future<Result<AppUser>> registerUser({
    required String email,
    required String password,
    required String name,
    required String phone,
    required UserRole role,
  }) async => Result.failure('not used');

  @override
  Future<Result<String>> registerDriverSecurely({
    required String email,
    required String password,
    required String name,
    required String phone,
    required String vehicleType,
  }) async => Result.failure('not used');
}

/// The real service touches Firebase and Supabase; both are stubbed out because
/// this test only cares about notification ordering.
class _FakeNotificationService extends NotificationService {
  _FakeNotificationService()
    : super(
        messaging: _NoopMessaging(),
        supabase: SupabaseClient('http://127.0.0.1', 'test-key'),
      );

  int removeTokenCalls = 0;

  @override
  Future<void> initialize(String userId) async {}

  @override
  Future<void> removeToken(String userId) async {
    removeTokenCalls++;
  }
}

class _NoopMessaging implements FirebaseMessaging {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('FirebaseMessaging is not used in this test');
}

void main() {
  group('Auth-driven tracking lifecycle (logout ordering)', () {
    late _FakeTrackingRepository trackingRepository;
    late _FakeLocationService locationService;
    late TrackingProvider trackingProvider;
    late _FakeAuthRepository authRepository;
    late AuthProvider authProvider;

    setUp(() {
      trackingRepository = _FakeTrackingRepository();
      locationService = _FakeLocationService(trackingRepository);
      trackingProvider = TrackingProvider(
        trackingRepository: trackingRepository,
        locationService: locationService,
      );
      authRepository = _FakeAuthRepository(_user('driver-1'));
      authProvider = AuthProvider(
        authRepository: authRepository,
        notificationService: _FakeNotificationService(),
      );

      // Mirror _AuthGateState: reconcile on every auth notification, including
      // the loading toggles that signOut performs.
      authProvider.addListener(() {
        unawaited(
          trackingProvider.reconcileTrackingForUser(authProvider.currentUser),
        );
      });
    });

    tearDown(() {
      trackingProvider.dispose();
      authProvider.dispose();
    });

    test('signing in starts the publisher for the driver', () async {
      expect(await authProvider.signIn('e@x.test', 'secret1'), isTrue);
      await pumpEventQueue();

      expect(locationService.startedDrivers, ['driver-1']);
      expect(trackingProvider.isTracking, isTrue);
    });

    test('identity is cleared before signOut notifies, so no reconcile can restart '
        'the publisher mid-signout', () async {
      await authProvider.signIn('e@x.test', 'secret1');
      await pumpEventQueue();

      // Simulate a session where publishing is not currently active (for
      // example the driver denied permission, or the OS stopped the stream).
      // Under the old ordering, signOut's loading notification fired while
      // the driver was still current and reconcile would issue a fresh
      // startTracking — resurrecting GPS in the middle of logout.
      await trackingProvider.stopTracking();
      await pumpEventQueue();
      final startsAtSignOut = locationService.startCalls;

      // Hold the network sign-out open and inspect the in-flight state.
      authRepository.signOutGate = Completer<void>();
      final signingOut = authProvider.signOut();
      await pumpEventQueue();

      // The provider must already see a signed-out session here. If it still
      // reported the driver, the gate listener would reconcile against a
      // driver and be free to (re)start publishing during logout.
      expect(authProvider.currentUser, isNull);
      expect(authProvider.isAuthenticated, isFalse);
      expect(trackingProvider.isTracking, isFalse);
      expect(trackingProvider.trackedDriverId, isNull);
      expect(
        locationService.startCalls,
        startsAtSignOut,
        reason: 'signOut must never trigger startTracking',
      );

      authRepository.signOutGate!.complete();
      await signingOut;
      await pumpEventQueue();

      expect(locationService.stopCalls, greaterThanOrEqualTo(1));
      expect(trackingProvider.isTracking, isFalse);
    });

    test(
      'returning from the background does not restart a healthy publisher',
      () async {
        await authProvider.signIn('e@x.test', 'secret1');
        await pumpEventQueue();
        final startsBeforeResume = locationService.startCalls;

        // DriverDashboardScreen calls this on AppLifecycleState.resumed.
        await trackingProvider.resumeTrackingForUser(authProvider.currentUser);

        expect(
          locationService.startCalls,
          startsBeforeResume,
          reason: 'a running stream must survive background/foreground',
        );
        expect(trackingProvider.isTracking, isTrue);
      },
    );

    test(
      'returning from the background recovers a publisher that the OS stopped',
      () async {
        await authProvider.signIn('e@x.test', 'secret1');
        await pumpEventQueue();

        // The OS may kill the foreground service; the provider then reports
        // stopped and resume must re-establish exactly one publisher.
        locationService.stateOverride = LocationTrackingState.stopped;
        final startsBeforeResume = locationService.startCalls;

        await trackingProvider.resumeTrackingForUser(authProvider.currentUser);

        expect(locationService.startCalls, startsBeforeResume + 1);
        expect(locationService.startedDrivers.last, 'driver-1');
        expect(trackingProvider.isTracking, isTrue);
      },
    );

    test(
      'resume never starts tracking for an admin or a signed-out session',
      () async {
        await trackingProvider.resumeTrackingForUser(null);
        await trackingProvider.resumeTrackingForUser(
          AppUser(
            id: 'admin-1',
            name: 'Admin',
            email: 'a@x.test',
            phone: '',
            role: UserRole.ADMIN,
            createdAt: DateTime(2026, 1, 1),
            updatedAt: DateTime(2026, 1, 1),
          ),
        );

        expect(locationService.startCalls, 0);
        expect(trackingProvider.isTracking, isFalse);
      },
    );
  });
}
