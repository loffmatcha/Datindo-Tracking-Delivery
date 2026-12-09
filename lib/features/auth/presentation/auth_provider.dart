import 'package:flutter/foundation.dart';

import 'package:dispatch_tracking/features/auth/data/auth_repository.dart';
import 'package:dispatch_tracking/features/auth/domain/user_model.dart';
import 'package:dispatch_tracking/core/services/notification_service.dart';

/// Authentication state provider.
class AuthProvider extends ChangeNotifier {
  final AuthRepository _authRepository;
  final NotificationService _notificationService;

  AppUser? _currentUser;
  bool _isLoading = false;
  String? _error;

  AuthProvider({
    required AuthRepository authRepository,
    required NotificationService notificationService,
  })  : _authRepository = authRepository,
        _notificationService = notificationService;

  AppUser? get currentUser => _currentUser;
  bool get isLoading => _isLoading;
  String? get error => _error;
  bool get isAuthenticated => _currentUser != null;
  bool get isAdmin => _currentUser?.isAdmin ?? false;
  bool get isDriver => _currentUser?.isDriver ?? false;
  String get userId => _currentUser?.id ?? '';

  /// Initialize auth state from Firebase.
  Future<void> initialize() async {
    _setLoading(true);

    final firebaseUser = _authRepository.currentFirebaseUser;
    if (firebaseUser != null) {
      final result = await _authRepository.getCurrentUserProfile();
      result.when(
        success: (user) {
          _currentUser = user;
          _notificationService.initialize(user.id);
        },
        failure: (error) {
          _error = error;
        },
      );
    }

    _setLoading(false);
  }

  /// Sign in.
  Future<bool> signIn(String email, String password) async {
    _setLoading(true);
    _error = null;

    final result = await _authRepository.signIn(email, password);
    return result.when(
      success: (user) {
        _currentUser = user;
        _notificationService.initialize(user.id);
        _setLoading(false);
        return true;
      },
      failure: (error) {
        _error = error;
        _setLoading(false);
        return false;
      },
    );
  }

  /// Sign out.
  Future<void> signOut() async {
    _setLoading(true);

    if (_currentUser != null) {
      await _notificationService.removeToken(_currentUser!.id);
    }

    await _authRepository.signOut();
    _currentUser = null;
    _error = null;
    _setLoading(false);
  }

  /// Clear error.
  void clearError() {
    _error = null;
    notifyListeners();
  }

  void _setLoading(bool value) {
    _isLoading = value;
    notifyListeners();
  }
}
