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

// Providers
import 'package:dispatch_tracking/features/auth/presentation/auth_provider.dart';
import 'package:dispatch_tracking/features/drivers/presentation/driver_provider.dart';
import 'package:dispatch_tracking/features/tasks/presentation/task_provider.dart';
import 'package:dispatch_tracking/features/history/presentation/history_provider.dart';
import 'package:dispatch_tracking/features/tracking/presentation/tracking_provider.dart';

// Screens
import 'package:dispatch_tracking/features/auth/presentation/login_screen.dart';
import 'package:dispatch_tracking/features/auth/presentation/admin_dashboard_screen.dart';
import 'package:dispatch_tracking/features/auth/presentation/driver_dashboard_screen.dart';

// Theme
import 'package:dispatch_tracking/app/theme/app_theme.dart';
import 'package:dispatch_tracking/core/utils/widgets.dart';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:dispatch_tracking/core/constants/supabase_config.dart';

void main() async {
  // Pastikan baris ini ada di paling atas sebelum inisialisasi Firebase
  WidgetsFlutterBinding.ensureInitialized(); 

  // Inisialisasi Firebase (untuk FCM)
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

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
    final notificationService = NotificationService();
    final locationService = LocationService(
      trackingRepository: trackingRepository,
    );

    return MultiProvider(
      providers: [
        // Repositories (available for direct use in forms like DriverFormScreen)
        Provider<AuthRepository>.value(value: authRepository),
        Provider<DriverRepository>.value(value: driverRepository),
        Provider<TaskRepository>.value(value: taskRepository),
        Provider<HistoryRepository>.value(value: historyRepository),
        Provider<TrackingRepository>.value(value: trackingRepository),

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
          create: (_) => TrackingProvider(
            trackingRepository: trackingRepository,
            locationService: locationService,
          ),
        ),
      ],
      child: MaterialApp(
        title: 'Dispatch & Tracking',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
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

class _AuthGateState extends State<AuthGate> {
  bool _initialized = false;

  @override
  void initState() {
    super.initState();
    _initAuth();
  }

  Future<void> _initAuth() async {
    await context.read<AuthProvider>().initialize();
    if (mounted) {
      setState(() => _initialized = true);
    }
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
                color: Color(0xFF1565C0),
              ),
              SizedBox(height: 16),
              Text(
                'Dispatch & Tracking',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF1565C0),
                ),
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
        if (auth.isLoading) {
          return const Scaffold(
            body: LoadingWidget(message: 'Memuat...'),
          );
        }

        if (!auth.isAuthenticated) {
          return const LoginScreen();
        }

        if (auth.isAdmin) {
          return const AdminDashboardScreen();
        }

        return const DriverDashboardScreen();
      },
    );
  }
}
