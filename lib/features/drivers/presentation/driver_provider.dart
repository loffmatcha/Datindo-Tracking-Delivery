import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:dispatch_tracking/features/drivers/data/driver_repository.dart';
import 'package:dispatch_tracking/features/drivers/domain/driver_model.dart';

/// Driver management state provider.
class DriverProvider extends ChangeNotifier {
  final DriverRepository _driverRepository;

  List<Driver> _drivers = [];
  Driver? _selectedDriver;
  bool _isLoading = false;
  String? _error;
  StreamSubscription? _subscription;

  DriverProvider({required DriverRepository driverRepository})
      : _driverRepository = driverRepository;

  List<Driver> get drivers => _drivers;
  Driver? get selectedDriver => _selectedDriver;
  bool get isLoading => _isLoading;
  String? get error => _error;

  /// Start listening to drivers stream.
  Future<void> listenToDrivers() async {
    await loadDrivers(); // initial fetch

    _subscription?.cancel();
    _subscription = _driverRepository.getDriversStream().listen(
      (driversList) {
        _drivers = driversList;
        _isLoading = false;
        _error = null;
        notifyListeners();
      },
      onError: (e) {
        print('Realtime driver stream error (falling back to initial data): $e');
        _isLoading = false;
        notifyListeners();
      },
    );
  }

  /// Load drivers (one-shot).
  Future<void> loadDrivers() async {
    _setLoading(true);
    final result = await _driverRepository.getDrivers();
    result.when(
      success: (drivers) {
        _drivers = drivers;
        _error = null;
      },
      failure: (error) {
        _error = error;
      },
    );
    _setLoading(false);
  }

  /// Get a single driver.
  Future<void> selectDriver(String driverId) async {
    _setLoading(true);
    final result = await _driverRepository.getDriver(driverId);
    result.when(
      success: (driver) {
        _selectedDriver = driver;
        _error = null;
      },
      failure: (error) {
        _error = error;
      },
    );
    _setLoading(false);
  }

  /// Create a new driver profile.
  Future<bool> createDriver(Driver driver) async {
    _setLoading(true);
    final result = await _driverRepository.createDriver(driver);
    _setLoading(false);
    return result.when(
      success: (_) => true,
      failure: (error) {
        _error = error;
        notifyListeners();
        return false;
      },
    );
  }

  /// Update driver profile.
  Future<bool> updateDriver(Driver driver) async {
    _setLoading(true);
    final result = await _driverRepository.updateDriver(driver);
    _setLoading(false);
    return result.when(
      success: (_) => true,
      failure: (error) {
        _error = error;
        notifyListeners();
        return false;
      },
    );
  }

  /// Update online status.
  Future<bool> updateOnlineStatus(String driverId, bool isOnline) async {
    final result = await _driverRepository.updateOnlineStatus(driverId, isOnline);
    return result.isSuccess;
  }

  /// Delete driver.
  Future<bool> deleteDriver(String driverId) async {
    _setLoading(true);
    final result = await _driverRepository.deleteDriver(driverId);
    _setLoading(false);
    return result.when(
      success: (_) => true,
      failure: (error) {
        _error = error;
        notifyListeners();
        return false;
      },
    );
  }

  void clearError() {
    _error = null;
    notifyListeners();
  }

  void _setLoading(bool value) {
    _isLoading = value;
    notifyListeners();
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }
}
