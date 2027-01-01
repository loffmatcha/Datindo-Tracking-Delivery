import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:dispatch_tracking/core/errors/result.dart';
import 'package:dispatch_tracking/core/utils/app_time.dart';
import 'package:dispatch_tracking/features/drivers/domain/driver_model.dart';

/// Repository for driver CRUD operations (Supabase).
class DriverRepository {
  final SupabaseClient _supabase;

  DriverRepository({SupabaseClient? supabase})
    : _supabase = supabase ?? Supabase.instance.client;

  /// Get all drivers (realtime stream via the driver_profiles view).
  /// The view joins drivers + users so name/phone are always available.
  Stream<List<Driver>> getDriversStream() {
    // Supabase .stream() only works on actual tables, not views.
    // So we stream 'drivers' table and then do a one-shot fetch with join
    // whenever the stream emits. This way we get realtime + names.
    return _supabase.from('drivers').stream(primaryKey: ['id']).asyncMap((
      _,
    ) async {
      // Whenever drivers table changes, re-fetch with join
      try {
        final response = await _supabase
            .from('drivers')
            .select('*, users(name, phone, email)')
            .order('created_at', ascending: false);
        return response.map((doc) => Driver.fromJson(doc)).toList();
      } catch (e) {
        print('Error in getDriversStream: \$e');
        rethrow; // jangan ganti data dengan daftar kosong; provider akan resubscribe
      }
    });
  }

  /// Get all drivers (one-shot with joined user data).
  Future<Result<List<Driver>>> getDrivers() async {
    try {
      final response = await _supabase
          .from('drivers')
          .select('*, users(name, phone, email)')
          .order('created_at', ascending: false);
      final drivers = response.map((doc) => Driver.fromJson(doc)).toList();
      return Result.success(drivers);
    } catch (e) {
      print('Error getDrivers: \$e');
      return Result.failure('Gagal memuat daftar driver: \$e');
    }
  }

  /// Get a single driver by ID.
  Future<Result<Driver>> getDriver(String driverId) async {
    try {
      final response = await _supabase
          .from('drivers')
          .select('*, users(name, phone, email)')
          .eq('id', driverId)
          .maybeSingle();
      if (response == null) {
        return Result.failure('Driver tidak ditemukan.');
      }
      return Result.success(Driver.fromJson(response));
    } catch (e) {
      print('Error getDriver: \$e');
      return Result.failure('Gagal memuat data driver: \$e');
    }
  }

  /// Create a new driver profile.
  Future<Result<void>> createDriver(Driver driver) async {
    try {
      await _supabase.from('drivers').insert(driver.toJson());
      return Result.success(null);
    } catch (e) {
      return Result.failure('Gagal membuat profil driver.');
    }
  }

  /// Update driver profile.
  Future<Result<void>> updateDriver(Driver driver) async {
    try {
      await _supabase
          .from('drivers')
          .update({
            'vehicle_type': driver.vehicleType,
            'is_online': driver.isOnline,
            'updated_at': AppTime.nowUtcIso(),
          })
          .eq('id', driver.id);

      // Update name and phone in users table if provided
      if (driver.name != null || driver.phone != null) {
        final userUpdates = <String, dynamic>{
          'updated_at': AppTime.nowUtcIso(),
        };
        if (driver.name != null) userUpdates['name'] = driver.name;
        if (driver.phone != null) userUpdates['phone'] = driver.phone;
        await _supabase.from('users').update(userUpdates).eq('id', driver.id);
      }

      return Result.success(null);
    } catch (e) {
      return Result.failure('Gagal memperbarui data driver.');
    }
  }

  /// Update driver online status.
  Future<Result<void>> updateOnlineStatus(
    String driverId,
    bool isOnline,
  ) async {
    try {
      await _supabase
          .from('drivers')
          .update({'is_online': isOnline, 'updated_at': AppTime.nowUtcIso()})
          .eq('id', driverId);
      return Result.success(null);
    } catch (e) {
      return Result.failure('Gagal memperbarui status online.');
    }
  }

  /// Get online drivers only.
  Future<Result<List<Driver>>> getOnlineDrivers() async {
    try {
      final response = await _supabase
          .from('drivers')
          .select('*, users(name, phone, email)')
          .eq('is_online', true);
      final drivers = response.map((doc) => Driver.fromJson(doc)).toList();
      return Result.success(drivers);
    } catch (e) {
      print('Error getOnlineDrivers: \$e');
      return Result.failure('Gagal mengambil daftar driver online: \$e');
    }
  }

  /// Delete driver account (Supabase Auth + profile + driver row) through the
  /// admin-only Edge Function. History rows are preserved server-side.
  Future<Result<void>> deleteDriver(String driverId) async {
    try {
      final response = await _supabase.functions.invoke(
        'delete-driver-account',
        body: {'driverId': driverId},
      );
      final data = response.data;
      if (data is Map && data['success'] == true) {
        return Result.success(null);
      }
      final code = data is Map ? data['code']?.toString() : null;
      switch (code) {
        case 'DRIVER_HAS_ACTIVE_TASKS':
          return Result.failure(
            'Driver masih memiliki tugas aktif. Alihkan tugas lewat Ganti Driver terlebih dahulu.',
          );
        case 'DRIVER_NOT_FOUND':
          return Result.failure('Driver tidak ditemukan.');
        case 'ADMIN_ONLY':
          return Result.failure('Hanya admin yang dapat menghapus driver.');
        case 'CANNOT_DELETE_SELF':
          return Result.failure('Akun yang sedang digunakan tidak dapat dihapus.');
        default:
          final message = data is Map ? data['message']?.toString() : null;
          return Result.failure(message ?? 'Gagal menghapus driver.');
      }
    } on FunctionException catch (e) {
      final details = e.details;
      if (details is Map && details['code'] == 'DRIVER_HAS_ACTIVE_TASKS') {
        return Result.failure(
          'Driver masih memiliki tugas aktif. Alihkan tugas lewat Ganti Driver terlebih dahulu.',
        );
      }
      return Result.failure('Gagal menghapus driver.');
    } catch (_) {
      return Result.failure('Gagal menghapus driver. Periksa koneksi internet.');
    }
  }
}
