import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:dispatch_tracking/core/errors/result.dart';
import 'package:dispatch_tracking/core/utils/app_time.dart';
import 'package:dispatch_tracking/features/vehicles/domain/vehicle_plate.dart';

/// CRUD for master vehicle plates (Supabase).
class VehiclePlateRepository {
  final SupabaseClient _supabase;

  VehiclePlateRepository({SupabaseClient? supabase})
    : _supabase = supabase ?? Supabase.instance.client;

  Stream<List<VehiclePlate>> getPlatesStream() {
    return _supabase
        .from('vehicle_plates')
        .stream(primaryKey: ['id'])
        .order('plate_number', ascending: true)
        .map((list) => list.map(VehiclePlate.fromJson).toList());
  }

  Future<Result<List<VehiclePlate>>> getPlates() async {
    try {
      final rows = await _supabase
          .from('vehicle_plates')
          .select()
          .order('plate_number', ascending: true);
      return Result.success(rows.map(VehiclePlate.fromJson).toList());
    } catch (e) {
      return Result.failure('Gagal memuat data plat nomor.');
    }
  }

  Future<Result<void>> createPlate({
    required String plateNumber,
    required String vehicleType,
  }) async {
    try {
      await _supabase.from('vehicle_plates').insert({
        'plate_number': plateNumber.trim().toUpperCase(),
        'vehicle_type': vehicleType.trim(),
        'is_active': true,
      });
      return Result.success(null);
    } on PostgrestException catch (e) {
      if (e.code == '23505') {
        return Result.failure('Plat nomor sudah terdaftar.');
      }
      return Result.failure('Gagal menambah plat nomor.');
    } catch (_) {
      return Result.failure('Gagal menambah plat nomor.');
    }
  }

  Future<Result<void>> updatePlate({
    required String id,
    required String plateNumber,
    required String vehicleType,
  }) async {
    try {
      await _supabase
          .from('vehicle_plates')
          .update({
            'plate_number': plateNumber.trim().toUpperCase(),
            'vehicle_type': vehicleType.trim(),
            'updated_at': AppTime.nowUtcIso(),
          })
          .eq('id', id);
      return Result.success(null);
    } on PostgrestException catch (e) {
      if (e.code == '23505') {
        return Result.failure('Plat nomor sudah terdaftar.');
      }
      return Result.failure('Gagal menyimpan plat nomor.');
    } catch (_) {
      return Result.failure('Gagal menyimpan plat nomor.');
    }
  }

  Future<Result<void>> setActive(String id, bool isActive) async {
    try {
      await _supabase
          .from('vehicle_plates')
          .update({
            'is_active': isActive,
            'updated_at': AppTime.nowUtcIso(),
          })
          .eq('id', id);
      return Result.success(null);
    } catch (_) {
      return Result.failure('Gagal memperbarui status plat nomor.');
    }
  }

  Future<Result<void>> deletePlate(String id) async {
    try {
      await _supabase.from('vehicle_plates').delete().eq('id', id);
      return Result.success(null);
    } catch (_) {
      return Result.failure('Gagal menghapus plat nomor.');
    }
  }
}
