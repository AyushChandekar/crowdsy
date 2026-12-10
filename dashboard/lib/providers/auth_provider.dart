import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import '../services/auth_service.dart';
import '../services/notification_service.dart';

class AuthProvider extends ChangeNotifier {
  final AuthService _authService = AuthService();
  final NotificationService _notifications = NotificationService();

  // City/role the FCM topics were subscribed with, so logout can unsubscribe
  // from exactly the same topics.
  String? _subscribedCity;
  String? _subscribedRole;

  User? _user;
  String _role = '';
  bool _isLoading = true;
  String? _errorMessage;
  StreamSubscription<User?>? _authSubscription;

  AuthProvider() {
    _authSubscription = _authService.authStateChanges.listen(_onAuthStateChanged);
  }

  User? get user => _user;
  String get role => _role;
  bool get isLoading => _isLoading;
  bool get isAuthenticated => _user != null;
  String? get errorMessage => _errorMessage;

  Future<void> _onAuthStateChanged(User? firebaseUser) async {
    _user = firebaseUser;
    if (firebaseUser != null) {
      _role = await _authService.getUserRole(firebaseUser.uid);

      // Subscribe to the FCM topics the backend publishes to
      // (`city_<City>`, `role_<role>`, `all_users`). Without this the
      // client never receives broadcast/city/role push notifications.
      try {
        final profile = await _authService.getUserProfile(firebaseUser.uid);
        final city = (profile?['city'] ?? '').toString();
        await _notifications.subscribeDefaults(city: city, role: _role);
        _subscribedCity = city;
        _subscribedRole = _role;
      } catch (e) {
        debugPrint('FCM topic subscription failed: $e');
      }
    } else {
      // Signed out — drop the topics subscribed at login.
      final city = _subscribedCity;
      final role = _subscribedRole;
      _subscribedCity = null;
      _subscribedRole = null;
      if (city != null || role != null) {
        try {
          await _notifications.unsubscribeDefaults(
            city: city ?? '',
            role: role ?? '',
          );
        } catch (e) {
          debugPrint('FCM topic unsubscription failed: $e');
        }
      }
      _role = '';
    }
    _isLoading = false;
    notifyListeners();
  }

  Future<bool> login(String email, String password) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await _authService.signIn(email, password);
      return true;
    } on FirebaseAuthException catch (e) {
      _errorMessage = _mapAuthError(e.code);
      _isLoading = false;
      notifyListeners();
      return false;
    } catch (e) {
      _errorMessage = 'An unexpected error occurred. Please try again.';
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  Future<bool> signUp({
    required String email,
    required String password,
    required String name,
    required String role,
    required String city,
    String? serviceType,
  }) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await _authService.signUp(
        email: email,
        password: password,
        name: name,
        role: role,
        city: city,
        serviceType: serviceType,
      );
      return true;
    } on FirebaseAuthException catch (e) {
      _errorMessage = _mapAuthError(e.code);
      _isLoading = false;
      notifyListeners();
      return false;
    } catch (e) {
      _errorMessage = e.toString();
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  Future<void> logout() async {
    _isLoading = true;
    notifyListeners();
    await _authService.signOut();
  }

  Future<Map<String, dynamic>?> getUserProfile(String uid) async {
    return await _authService.getUserProfile(uid);
  }

  String _mapAuthError(String code) {
    switch (code) {
      case 'user-not-found':
        return 'No account found with this email address.';
      case 'wrong-password':
        return 'Incorrect password. Please try again.';
      case 'invalid-email':
        return 'Invalid email address format.';
      case 'user-disabled':
        return 'This account has been disabled.';
      case 'too-many-requests':
        return 'Too many failed attempts. Please try again later.';
      case 'invalid-credential':
        return 'Invalid credentials. Please check your email and password.';
      default:
        return 'Authentication failed. Please try again.';
    }
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    super.dispose();
  }
}
