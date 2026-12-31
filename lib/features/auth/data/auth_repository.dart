import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:dispatch_tracking/core/constants/enums.dart';
import 'package:dispatch_tracking/core/errors/result.dart';
import 'package:dispatch_tracking/features/auth/domain/user_model.dart';

/// Repository for authentication and user profile operations (Supabase).
class AuthRepository {
  final SupabaseClient _supabase;

  AuthRepository({SupabaseClient? supabase})
    : _supabase = supabase ?? Supabase.instance.client;

  User? get currentFirebaseUser => _supabase.auth.currentUser;

  Stream<User?> get authStateChanges =>
      _supabase.auth.onAuthStateChange.map((event) => event.session?.user);

  /// Sign in with email and password, then fetch user profile.
  Future<Result<AppUser>> signIn(String email, String password) async {
    try {
      final response = await _supabase.auth.signInWithPassword(
        email: email.trim(),
        password: password,
      );

      if (response.user == null) {
        return Result.failure('Login gagal. Silakan coba lagi.');
      }

      final userData = await _supabase
          .from('users')
          .select()
          .eq('id', response.user!.id)
          .maybeSingle();

      if (userData == null) {
        return Result.failure('Profil pengguna tidak ditemukan.');
      }

      return Result.success(
        AppUser(
          id: userData['id'],
          name: userData['name'],
          email: userData['email'],
          phone: userData['phone'],
          role: UserRole.fromString(userData['role']),
          createdAt: DateTime.parse(userData['created_at']),
          updatedAt: DateTime.parse(userData['updated_at']),
        ),
      );
    } on AuthException catch (e) {
      return Result.failure(_mapAuthError(e.message));
    } catch (e) {
      return Result.failure(
        'Terjadi kesalahan. Periksa koneksi dan coba lagi.',
      );
    }
  }

  /// Sign out.
  Future<Result<void>> signOut() async {
    try {
      await _supabase.auth.signOut();
      return Result.success(null);
    } catch (e) {
      return Result.failure('Gagal keluar. Coba lagi.');
    }
  }

  /// Get current user profile from Supabase.
  Future<Result<AppUser>> getCurrentUserProfile() async {
    try {
      final user = _supabase.auth.currentUser;
      if (user == null) {
        return Result.failure('Tidak ada pengguna yang login.');
      }

      final userData = await _supabase
          .from('users')
          .select()
          .eq('id', user.id)
          .maybeSingle();

      if (userData == null) {
        return Result.failure('Profil pengguna tidak ditemukan.');
      }

      return Result.success(
        AppUser(
          id: userData['id'],
          name: userData['name'],
          email: userData['email'],
          phone: userData['phone'],
          role: UserRole.fromString(userData['role']),
          createdAt: DateTime.parse(userData['created_at']),
          updatedAt: DateTime.parse(userData['updated_at']),
        ),
      );
    } catch (e) {
      return Result.failure('Gagal memuat profil. Periksa koneksi.');
    }
  }

  /// Create user profile in Supabase (used during user registration).
  Future<Result<void>> createUserProfile(AppUser user) async {
    try {
      await _supabase.from('users').upsert({
        'id': user.id,
        'name': user.name,
        'email': user.email,
        'phone': user.phone,
        'role': user.role.name,
      });
      return Result.success(null);
    } catch (e) {
      return Result.failure('Gagal membuat profil pengguna.');
    }
  }

  /// Register a new user with email/password and create profile.
  Future<Result<AppUser>> registerUser({
    required String email,
    required String password,
    required String name,
    required String phone,
    required UserRole role,
  }) async {
    try {
      final response = await _supabase.auth.signUp(
        email: email.trim(),
        password: password,
        data: {'name': name, 'phone': phone, 'role': role.name},
      );

      if (response.user == null) {
        return Result.failure('Registrasi gagal.');
      }

      final user = AppUser(
        id: response.user!.id,
        name: name,
        email: email.trim(),
        phone: phone,
        role: role,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      return Result.success(user);
    } on AuthException catch (e) {
      return Result.failure(_mapAuthError(e.message));
    } catch (e) {
      return Result.failure('Gagal mendaftarkan pengguna.');
    }
  }

  /// Register a driver securely via Edge Function to prevent session swap on the client.
  Future<Result<String>> registerDriverSecurely({
    required String email,
    required String password,
    required String name,
    required String phone,
    required String vehicleType,
  }) async {
    try {
      final response = await _supabase.functions.invoke(
        'create-driver-account',
        body: buildDriverAccountPayload(
          email: email,
          password: password,
          name: name,
          phone: phone,
          vehicleType: vehicleType,
        ),
      );

      final data = response.data;
      if (data['success'] == true) {
        return Result.success(data['driverId'] as String);
      } else {
        return Result.failure(data['message'] ?? 'Registrasi driver gagal.');
      }
    } on FunctionException catch (e) {
      return Result.failure(_mapDriverCreationError(e));
    } catch (_) {
      return Result.failure(
        'Gagal membuat akun driver. Periksa koneksi internet.',
      );
    }
  }

  /// Exact request body for the Admin-only `create-driver-account` function.
  ///
  /// A plate is deliberately absent: task plates live on `tasks.license_plate`
  /// and the driver profile column is legacy-only, so new accounts never write
  /// it.
  @visibleForTesting
  static Map<String, dynamic> buildDriverAccountPayload({
    required String email,
    required String password,
    required String name,
    required String phone,
    required String vehicleType,
  }) {
    return {
      'email': email.trim(),
      'password': password,
      'name': name.trim(),
      'phone': phone.trim(),
      'vehicleType': vehicleType,
    };
  }

  String _mapDriverCreationError(FunctionException error) {
    final details = error.details;
    if (details is Map) {
      final rawMessage = details['message'];
      if (rawMessage is String && rawMessage.trim().isNotEmpty) {
        final message = rawMessage.trim();
        if (message.contains('AUTH_REQUIRED')) {
          return 'Sesi Anda telah berakhir. Silakan login kembali.';
        }
        if (message.contains('ADMIN_ONLY')) {
          return 'Hanya Admin yang dapat menambah akun driver.';
        }
        if (message.toLowerCase().contains('already')) {
          return 'Email sudah terdaftar. Gunakan email lain.';
        }
        return message;
      }
    }

    if (error.status == 401) {
      return 'Sesi Anda telah berakhir. Silakan login kembali.';
    }
    if (error.status == 403) {
      return 'Hanya Admin yang dapat menambah akun driver.';
    }
    return 'Gagal membuat akun driver (HTTP ${error.status}).';
  }

  /// Map Auth error messages.
  String _mapAuthError(String message) {
    if (message.contains('not found') ||
        message.contains('Invalid login credentials')) {
      return 'Email atau password salah.';
    }
    if (message.contains('already registered')) {
      return 'Email sudah digunakan.';
    }
    if (message.contains('weak')) {
      return 'Password terlalu lemah.';
    }
    final lower = message.toLowerCase();
    if (lower.contains('socket') ||
        lower.contains('network') ||
        lower.contains('host lookup') ||
        lower.contains('timed out') ||
        lower.contains('connection')) {
      return 'Tidak ada koneksi internet. Periksa sinyal atau Wi-Fi Anda, lalu coba lagi.';
    }
    return 'Gagal masuk. Periksa email dan password, lalu coba lagi.';
  }
}
