import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:dispatch_tracking/core/utils/app_time.dart';
import 'package:dispatch_tracking/features/tracking/domain/driver_location_model.dart';

/// Repository for realtime driver location tracking (Supabase).
class TrackingRepository {
  final SupabaseClient _supabase;

  TrackingRepository({SupabaseClient? supabase})
    : _supabase = supabase ?? Supabase.instance.client;

  /// Update driver's live location.
  Future<void> updateLocation({
    required String driverId,
    required double latitude,
    required double longitude,
  }) async {
    try {
      await _supabase.from('locations').upsert({
        'driver_id': driverId,
        'latitude': latitude,
        'longitude': longitude,
        'updated_at': AppTime.nowUtcIso(),
      });
    } catch (_) {}
  }

  /// Stop tracking for a driver.
  Future<void> stopTracking(String driverId) async {
    try {
      // In Supabase we can either delete the location or set it to some "stopped" state.
      // Since the original RTDB kept `isTracking: false`, we delete the row for simplicity
      // or we can just ignore it since it won't be updated.
      await _supabase.from('locations').delete().eq('driver_id', driverId);
    } catch (_) {}
  }

  /// Get a specific driver's location (one-shot).
  Future<DriverLocation?> getDriverLocation(String driverId) async {
    try {
      final response = await _supabase
          .from('locations')
          .select()
          .eq('driver_id', driverId)
          .maybeSingle();
      if (response == null) return null;
      return DriverLocation.fromJson(response);
    } catch (_) {
      return null;
    }
  }

  /// Listen to a specific driver's location.
  Stream<DriverLocation?> getDriverLocationStream(String driverId) {
    return _supabase
        .from('locations')
        .stream(primaryKey: ['driver_id'])
        .eq('driver_id', driverId)
        .map((list) {
          if (list.isEmpty) return null;
          return DriverLocation.fromJson(list.first);
        });
  }

  /// Get all live locations (one-shot).
  Future<Map<String, DriverLocation>> getAllLocations() async {
    try {
      final response = await _supabase.from('locations').select();
      final result = <String, DriverLocation>{};
      for (final item in response) {
        result[item['driver_id']] = DriverLocation.fromJson(item);
      }
      return result;
    } catch (_) {
      return {};
    }
  }

  /// Listen to all live locations (for Admin map).
  Stream<Map<String, DriverLocation>> getAllLocationsStream() {
    return _supabase.from('locations').stream(primaryKey: ['driver_id']).map((
      list,
    ) {
      final result = <String, DriverLocation>{};
      for (final item in list) {
        // Assume if it's in the table, they are tracking. (stale ones might need to be filtered)
        final location = DriverLocation.fromJson(item);
        result[item['driver_id']] = location;
      }
      return result;
    });
  }
}
