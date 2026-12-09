import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../providers/auth_provider.dart';
import 'api_service.dart';
import 'route_service.dart';

class LocationTrackingService extends ChangeNotifier {
  final ApiService _apiService = ApiService();
  Timer? _timer;
  bool _isTracking = false;
  LatLng? _lastKnownLocation;
  String _vizMode = 'heat'; // Persistent visualization mode

  // Routing state
  bool _isRoutingMode = false;
  RouteResult? _routeResult;
  LatLng? _originPoint;
  LatLng? _destinationPoint;
  bool _pickingDestination = false;

  bool get isTracking => _isTracking;
  LatLng? get lastKnownLocation => _lastKnownLocation;
  String get vizMode => _vizMode;

  bool get isRoutingMode => _isRoutingMode;
  RouteResult? get routeResult => _routeResult;
  LatLng? get originPoint => _originPoint;
  LatLng? get destinationPoint => _destinationPoint;
  bool get pickingDestination => _pickingDestination;

  void setVizMode(String mode) {
    _vizMode = mode;
    notifyListeners();
  }

  void setRoutingMode(bool active) {
    _isRoutingMode = active;
    if (!active) {
      _routeResult = null;
      _originPoint = null;
      _destinationPoint = null;
      _pickingDestination = false;
    }
    notifyListeners();
  }

  void setPickingDestination(bool picking) {
    _pickingDestination = picking;
    notifyListeners();
  }

  void setRoutePoints(LatLng? origin, LatLng? destination) {
    _originPoint = origin;
    _destinationPoint = destination;
    notifyListeners();
  }

  void setRouteResult(RouteResult? result) {
    _routeResult = result;
    notifyListeners();
  }

  void toggleTracking(AuthProvider authProvider) {
    if (_isTracking) {
      stopTracking();
    } else {
      startTracking(authProvider);
    }
  }

  Future<void> startTracking(AuthProvider authProvider) async {
    if (_isTracking || authProvider.user == null) return;

    // Check permissions
    bool hasPermission = await _handlePermissions();
    if (!hasPermission) return;

    _isTracking = true;
    notifyListeners();

    // Initial update
    _updateLocation(authProvider);

    // Periodic update every 5 seconds
    _timer = Timer.periodic(const Duration(seconds: 5), (timer) {
      if (_isTracking) {
        _updateLocation(authProvider);
      }
    });
  }

  Future<bool> _handlePermissions() async {
    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) return false;
    }
    if (permission == LocationPermission.deniedForever) return false;
    return true;
  }

  /// Manually fetch the current user location once and store it.
  Future<LatLng?> fetchCurrentLocation(AuthProvider? authProvider) async {
    try {
      bool hasPermission = await _handlePermissions();
      if (!hasPermission) return null;

      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      );
      
      _lastKnownLocation = LatLng(position.latitude, position.longitude);
      
      if (authProvider != null && authProvider.user != null) {
        // Optionally update the server too
        _updateLocation(authProvider);
      }
      
      notifyListeners();
      return _lastKnownLocation;
    } catch (e) {
      debugPrint('Error fetching location: $e');
      return null;
    }
  }

  void stopTracking() {
    _timer?.cancel();
    _isTracking = false;
    notifyListeners();
  }

  Future<void> _updateLocation(AuthProvider authProvider) async {
    final user = authProvider.user;
    if (user == null) return;

    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      );

      _lastKnownLocation = LatLng(position.latitude, position.longitude);
      notifyListeners();

      // Fetch city from user profile or default to empty
      final userProfile = await authProvider.getUserProfile(user.uid);
      final city = userProfile?['city'] ?? 'Unknown';

      await _apiService.updateLocation(
        userId: user.uid,
        lat: position.latitude,
        lon: position.longitude,
        city: city,
      );
    } catch (e) {
      debugPrint('Error updating location: $e');
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _apiService.dispose();
    super.dispose();
  }
}
