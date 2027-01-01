import 'dart:async';

import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

import 'firebase_options.dart';

import 'package:provider/provider.dart';

// Repositories
import 'package:dispatch_tracking/features/auth/data/auth_repository.dart';
import 'package:dispatch_tracking/features/drivers/data/driver_repository.dart';
import 'package:dispatch_tracking/features/tasks/data/task_repository.dart';
import 'package:dispatch_tracking/features/history/data/history_repository.dart';
import 'package:dispatch_tracking/features/tracking/data/tracking_repository.dart';

// Services
import 'package:dispatch_tracking/core/services/location_service.dart';
import 'package:dispatch_tracking/core/services/notification_service.dart';
import 'package:dispatch_tracking/core/services/geocoding_service.dart';
import 'package:dispatch_tracking/core/services/routing_service.dart';
import 'package:dispatch_tracking/core/config/map_config.dart';
import 'package:dispatch_tracking/features/evidence/data/evidence_image_processor.dart';
import 'package:dispatch_tracking/features/evidence/data/evidence_queue_store.dart';
import 'package:dispatch_tracking/features/evidence/presentation/evidence_queue_controller.dart';

// Providers
import 'package:dispatch_tracking/features/auth/presentation/auth_provider.dart';
import 'package:dispatch_tracking/features/drivers/presentation/driver_provider.dart';
import 'package:dispatch_tracking/features/tasks/presentation/task_provider.dart';
import 'package:dispatch_tracking/features/history/presentation/history_provider.dart';
import 'package:dispatch_tracking/features/tracking/presentation/tracking_provider.dart';
import 'package:dispatch_tracking/features/vehicles/data/vehicle_plate_repository.dart';
import 'package:dispatch_tracking/features/vehicles/presentation/vehicle_plate_provider.dart';

// Screens
import 'package:dispatch_tracking/features/auth/presentation/login_screen.dart';
import 'package:dispatch_tracking/features/auth/presentation/admin_dashboard_screen.dart';
import 'package:dispatch_tracking/features/permissions/presentation/driver_access_gate.dart';

// Theme
import 'package:dispatch_tracking/app/theme/app_theme.dart';

import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:dispatch_tracking/core/constants/supabase_config.dart';
import 'package:dispatch_tracking/core/services/background_keeper.dart';
import 'package:dispatch_tracking/features/permissions/presentation/permission_onboarding_screen.dart';

void main() async {
  // Pastikan baris ini ada di paling atas sebelum inisialisasi Firebase
  WidgetsFlutterBinding.ensureInitialized();
  BackgroundKeeper.initCommunication();
  await initializeDateFormatting(
    'id_ID',
  ); // nama bulan/hari berbahasa Indonesia

  // Inisialisasi Firebase (untuk FCM)
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  // Register the background message handler before any other Firebase work.
  FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

  // Inisialisasi Supabase
  await Supabase.initialize(
    url: SupabaseConfig.url,
    publishableKey: SupabaseConfig.publishableKey,
  );

  runApp(const DispatchTrackingApp());
}

class DispatchTrackingApp extends StatelessWidget {
  const DispatchTrackingApp({super.key});

  @override
  Widget build(BuildContext context) {
    // Create repositories
    final authRepository = AuthRepository();
    final driverRepository = DriverRepository();
    final taskRepository = TaskRepository();
    final historyRepository = HistoryRepository();
    final trackingRepository = TrackingRepository();
    final vehiclePlateRepository = VehiclePlateRepository();
    final notificationService = NotificationService();
    final locationService = LocationService(
      trackingRepository: trackingRepository,
    );
    final geocodingService = GeocodingService(apiKey: MapConfig.apiKey);
    final routingService = RoutingService(apiKey: MapConfig.apiKey);
    final evidenceQueueStore = EvidenceQueueStore();

    return MultiProvider(
      providers: [
        // Repositories (available for direct use in forms like DriverFormScreen)
        Provider<AuthRepository>.value(value: authRepository),
        Provider<DriverRepository>.value(value: driverRepository),
        Provider<TaskRepository>.value(value: taskRepository),
        Provider<HistoryRepository>.value(value: historyRepository),
        Provider<TrackingRepository>.value(value: trackingRepository),
        Provider<LocationService>.value(value: locationService),
        Provider<GeocodingService>.value(value: geocodingService),
        Provider<RoutingService>.value(value: routingService),
        Provider<VehiclePlateRepository>.value(value: vehiclePlateRepository),

        // Providers
        ChangeNotifierProvider(
          create: (_) => AuthProvider(
            authRepository: authRepository,
            notificationService: notificationService,
          ),
        ),
        ChangeNotifierProvider(
          create: (_) => DriverProvider(driverRepository: driverRepository),
        ),
        ChangeNotifierProvider(
          create: (_) => TaskProvider(taskRepository: taskRepository),
        ),
        ChangeNotifierProvider(
          create: (_) => HistoryProvider(historyRepository: historyRepository),
        ),
        ChangeNotifierProvider(
          create: (_) =>
              VehiclePlateProvider(repository: vehiclePlateRepository),
        ),
        ChangeNotifierProvider(
          create: (_) => TrackingProvider(
            trackingRepository: trackingRepository,
            locationService: locationService,
          ),
        ),
        ChangeNotifierProvider(
          create: (_) => EvidenceQueueController(
            remote: taskRepository,
            store: evidenceQueueStore,
            processor: const EvidenceImageProcessor(),
          ),
        ),
      ],
      child: MaterialApp(
        title: 'DIW Tracking by Bening',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        // Phones: no effect. Tablets / browser: keep content at a readable
        // width. Text scale is allowed to grow with system settings but is
        // capped so fixed-size parts of the UI cannot break.
        builder: (context, child) => MediaQuery.withClampedTextScaling(
          minScaleFactor: 1.0,
          maxScaleFactor: 1.5,
          child: ColoredBox(
            color: Colors.grey.shade300,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: child ?? const SizedBox.shrink(),
              ),
            ),
          ),
        ),
        home: const AuthGate(),
      ),
    );
  }
}

/// Auth gate — routes to correct screen based on auth/role state.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> with WidgetsBindingObserver {
  bool _initialized = false;
  bool _onboardingCompleted = false;
  AuthProvider? _authProvider;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initAuth();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _authProvider?.removeListener(_onAuthChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    // Resume the evidence queue after the app returns to the foreground. The
    // controller re-checks ownership and only syncs the active Driver's items.
    unawaited(context.read<EvidenceQueueController>().syncNow());
  }

  Future<void> _initAuth() async {
    final auth = context.read<AuthProvider>();
    _authProvider = auth;
    // Auth is the single authority for the driver GPS publisher. Listening
    // here covers login, restored sessions, token refreshes that re-notify,
    // logout, and account switches.
    auth.addListener(_onAuthChanged);

    var onboardingCompleted = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      onboardingCompleted =
          prefs.getBool(PermissionOnboardingScreen.completedKey) ?? false;
    } catch (_) {
      // Storage unavailable: fall through to the onboarding screen once.
    }

    await auth.initialize();
    if (!mounted) return;

    setState(() {
      _initialized = true;
      _onboardingCompleted = onboardingCompleted;
    });
    await _reconcileTracking();
  }

  Future<void> _completeOnboarding() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(PermissionOnboardingScreen.completedKey, true);
    } catch (_) {
      // Even if persisting fails, let this session continue to login.
    }
    if (!mounted) return;
    setState(() => _onboardingCompleted = true);
  }

  void _onAuthChanged() {
    if (!mounted) return;
    unawaited(_reconcileTracking());
  }

  Future<void> _reconcileTracking() async {
    if (!mounted) return;
    final auth = context.read<AuthProvider>();
    await context.read<TrackingProvider>().reconcileTrackingForUser(
      auth.currentUser,
    );
    if (!mounted) return;
    // Evidence is bound to the authenticated Driver. Admin/signed-out sessions
    // never synchronize a driver's durable queue.
    await context.read<EvidenceQueueController>().reconcileForUser(
      auth.currentUser,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_initialized) {
      return const Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.local_shipping_rounded,
                size: 64,
                color: AppTheme.brandOrange,
              ),
              SizedBox(height: 16),
              Text(
                'DIW Tracking',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: AppTheme.brandOrange,
                ),
              ),
              SizedBox(height: 4),
              Text(
                'by Bening',
                style: TextStyle(fontSize: AppTheme.typeMeta, color: AppTheme.brandOrange),
              ),
              SizedBox(height: 24),
              CircularProgressIndicator(),
            ],
          ),
        ),
      );
    }

    return Consumer<AuthProvider>(
      builder: (context, auth, _) {
        // Do not replace the login form with a spinner while signing in:
        // that wiped the typed email/password and hid the error message.
        // The login button shows its own progress indicator.
        if (!auth.isAuthenticated) {
          if (!_onboardingCompleted) {
            return PermissionOnboardingScreen(
              onCompleted: _completeOnboarding,
            );
          }
          return const LoginScreen();
        }

        if (auth.isAdmin) {
          return const AdminDashboardScreen();
        }

        return DriverAccessGate(user: auth.currentUser!);
      },
    );
  }
}
