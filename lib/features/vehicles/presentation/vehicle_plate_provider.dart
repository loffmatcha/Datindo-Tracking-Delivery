import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:dispatch_tracking/features/vehicles/data/vehicle_plate_repository.dart';
import 'package:dispatch_tracking/features/vehicles/domain/vehicle_plate.dart';

/// State provider for the master vehicle plates.
class VehiclePlateProvider extends ChangeNotifier {
  final VehiclePlateRepository _repository;

  List<VehiclePlate> _plates = [];
  bool _isLoading = false;
  String? _error;
  StreamSubscription? _subscription;

  VehiclePlateProvider({required VehiclePlateRepository repository})
    : _repository = repository;

  List<VehiclePlate> get plates => _plates;
  List<VehiclePlate> get activePlates =>
      _plates.where((p) => p.isActive).toList();
  bool get isLoading => _isLoading;
  String? get error => _error;

  Future<void> listenToPlates({bool silent = false}) async {
    if (!silent) _setLoading(true);
    await _reload(silent: silent);

    await _subscription?.cancel();
    _subscription = _repository.getPlatesStream().listen(
      (plates) {
        _plates = plates;
        _error = null;
        _isLoading = false;
        notifyListeners();
      },
      onError: (_) {
        _isLoading = false;
        notifyListeners();
      },
    );
  }

  Future<void> loadPlates({bool silent = false}) async {
    if (!silent) _setLoading(true);
    await _reload(silent: silent);
    if (silent) {
      notifyListeners();
    } else {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> _reload({required bool silent}) async {
    final result = await _repository.getPlates();
    result.when(
      success: (plates) {
        _plates = plates;
        _error = null;
      },
      failure: (error) {
        if (!silent) _error = error;
      },
    );
  }

  Future<bool> createPlate({
    required String plateNumber,
    required String vehicleType,
  }) async {
    final result = await _repository.createPlate(
      plateNumber: plateNumber,
      vehicleType: vehicleType,
    );
    return result.when(
      success: (_) {
        _error = null;
        return true;
      },
      failure: (error) {
        _error = error;
        return false;
      },
    );
  }

  Future<bool> updatePlate({
    required String id,
    required String plateNumber,
    required String vehicleType,
  }) async {
    final result = await _repository.updatePlate(
      id: id,
      plateNumber: plateNumber,
      vehicleType: vehicleType,
    );
    return result.when(
      success: (_) {
        _error = null;
        return true;
      },
      failure: (error) {
        _error = error;
        return false;
      },
    );
  }

  Future<bool> setActive(String id, bool isActive) async {
    final result = await _repository.setActive(id, isActive);
    return result.when(
      success: (_) {
        _error = null;
        _plates = [
          for (final plate in _plates)
            if (plate.id == id)
              VehiclePlate(
                id: plate.id,
                plateNumber: plate.plateNumber,
                vehicleType: plate.vehicleType,
                isActive: isActive,
                createdAt: plate.createdAt,
                updatedAt: DateTime.now(),
              )
            else
              plate,
        ];
        notifyListeners();
        return true;
      },
      failure: (error) {
        _error = error;
        return false;
      },
    );
  }

  Future<bool> deletePlate(String id) async {
    final result = await _repository.deletePlate(id);
    return result.when(
      success: (_) {
        _error = null;
        _plates = _plates.where((plate) => plate.id != id).toList();
        notifyListeners();
        return true;
      },
      failure: (error) {
        _error = error;
        return false;
      },
    );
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
