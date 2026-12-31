import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:dispatch_tracking/features/drivers/data/driver_repository.dart';
import 'package:dispatch_tracking/features/drivers/domain/driver_model.dart';
import 'package:dispatch_tracking/core/utils/sync_log.dart';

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
  Future<void> listenToDrivers({bool silent = false}) async {
    await loadDrivers(silent: silent); // initial fetch

    _startPolling();
    _subscription?.cancel();
    _subscription = _driverRepository.getDriversStream().listen(
      (driversList) {
        _drivers = driversList;
        syncLog('stream', 'driver n=${driversList.length}');
        _isLoading = false;
        _error = null;
        notifyListeners();
      },
      onError: (e) {
        print('Realtime driver stream error (falling back to initial data): $e');
        _isLoading = false;
        notifyListeners();
        _scheduleResubscribe();
      },
      onDone: _scheduleResubscribe,
    );
  }

  /// Load drivers (one-shot).
  Future<void> loadDrivers({bool silent = false}) async {
    if (!silent) _setLoading(true);
    final result = await _driverRepository.getDrivers();
    result.when(
      success: (drivers) {
        _drivers = drivers;
        _error = null;
      },
      failure: (error) {
        if (!silent) _error = error;
      },
    );
    if (silent) {
      notifyListeners();
    } else {
      _setLoading(false);
    }
  }

  Timer? _retryTimer;
  Timer? _pollTimer;

  /// Jaring pengaman: ambil ulang daftar driver tiap 5 detik (diam-diam).
  /// UI hanya diperbarui jika ada perubahan, jadi tidak berkedip.
  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 5), (_) => _poll());
  }

  Future<void> _poll() async {
    if (_subscription == null) return;
    final result = await _driverRepository.getDrivers();
    result.when(
      success: (list) {
        if (_signature(list) != _signature(_drivers)) {
          _drivers = list;
          _error = null;
          syncLog('poll', 'driver BERUBAH n=${list.length}');
          notifyListeners();
        }
      },
      failure: (_) {},
    );
  }

  String _signature(List<Driver> l) => l
      .map((d) => '${d.id}|${d.isOnline}|${d.name}|${d.phone}|${d.vehicleType}')
      .join(';');

  /// Muat ulang sekarang (dipanggil saat tab Driver dibuka).
  Future<void> refreshNow() => _poll();

  void _scheduleResubscribe() {
    if (_retryTimer != null) return;
    _retryTimer = Timer(const Duration(seconds: 5), () {
      _retryTimer = null;
      if (_subscription != null) listenToDrivers(silent: true);
    });
  }

  /// Stops listeners and clears data (call on sign-out).
  void reset({bool notify = true}) {
    _subscription?.cancel();
    _subscription = null;
    _retryTimer?.cancel();
    _retryTimer = null;
    _pollTimer?.cancel();
    _pollTimer = null;
    _drivers = [];
    _selectedDriver = null;
    _isLoading = false;
    _error = null;
    if (notify) notifyListeners();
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
  ///
  /// Optimistic: the switch flips immediately, then the server is updated.
  /// If the server rejects it, the switch returns to its previous position.
  Future<bool> updateOnlineStatus(String driverId, bool isOnline) async {
    final index = _drivers.indexWhere((d) => d.id == driverId);
    final previous = index >= 0 ? _drivers[index] : null;
    if (previous != null) {
      _drivers = List.of(_drivers)..[index] = previous.copyWith(isOnline: isOnline);
      notifyListeners();
    }

    final result = await _driverRepository.updateOnlineStatus(driverId, isOnline);
    if (!result.isSuccess && previous != null) {
      final i = _drivers.indexWhere((d) => d.id == driverId);
      if (i >= 0) {
        _drivers = List.of(_drivers)..[i] = previous;
        notifyListeners();
      }
    }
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
    _retryTimer?.cancel();
    _subscription?.cancel();
    super.dispose();
  }
}
