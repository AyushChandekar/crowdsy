import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:geolocator/geolocator.dart';

import 'api_service.dart';

/// Background GPS location sharing service.
///
/// Periodically reads the device position and writes it to Firestore:
///  - `user_locations/{userId}` – the raw position for this user.
///  - `crowd_tiles/{tileId}` – aggregated user-count for a ~100 m grid cell
///    derived from simple lat/lon rounding.
///
/// Uses [Timer.periodic] (foreground only – no native background service).
class LocationService {
  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;
  final ApiService _apiService;

  Timer? _timer;
  Position? _lastPosition;
  String? _previousTileId;
  bool _tracking = false;

  static const Duration _interval = Duration(seconds: 30);

  LocationService({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
    ApiService? apiService,
  })  : _firestore = firestore ?? FirebaseFirestore.instance,
        _auth = auth ?? FirebaseAuth.instance,
        _apiService = apiService ?? ApiService();

  // ---------------------------------------------------------------------------
  // Public API
  // ---------------------------------------------------------------------------

  bool get isTracking => _tracking;

  Position? get currentPosition => _lastPosition;

  /// Begin periodic location updates.
  ///
  /// Returns `true` if tracking started successfully, `false` if permissions
  /// were denied or the location service is disabled.
  Future<bool> startTracking() async {
    if (_tracking) return true;

    final permitted = await _ensurePermissions();
    if (!permitted) return false;

    _tracking = true;

    // Fire immediately, then every [_interval].
    await _tick();
    _timer = Timer.periodic(_interval, (_) => _tick());
    return true;
  }

  /// Stop periodic location updates and remove this user from the current
  /// crowd tile.
  Future<void> stopTracking() async {
    _timer?.cancel();
    _timer = null;
    _tracking = false;

    // Decrement the tile we were counted in, if any.
    await _removeFromPreviousTile();
    _previousTileId = null;
    _lastPosition = null;
  }

  // ---------------------------------------------------------------------------
  // Internals
  // ---------------------------------------------------------------------------

  Future<void> _tick() async {
    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 0,
        ),
      );

      _lastPosition = position;

      final userId = _auth.currentUser?.uid;
      if (userId == null) return;

      // Write operations can run in parallel.
      await Future.wait([
        _updateUserLocation(userId, position),
        _updateCrowdTile(userId, position),
        _updateLocationApi(userId, position),
      ]);
    } catch (e) {
      // Swallow errors so the timer keeps running. In a production app you
      // might log to Crashlytics here.
    }
  }

  /// Writes the latest position to `user_locations/{userId}`.
  Future<void> _updateUserLocation(String userId, Position position) {
    return _firestore.collection('user_locations').doc(userId).set({
      'latitude': position.latitude,
      'longitude': position.longitude,
      'accuracy': position.accuracy,
      'heading': position.heading,
      'speed': position.speed,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Future<void> _updateLocationApi(String userId, Position position) async {
    try {
      final city = await _getUserCity(userId);
      await _apiService.updateLocation(
        userId: userId,
        lat: position.latitude,
        lon: position.longitude,
        city: city,
        speed: position.speed >= 0 ? position.speed : null,
        heading: position.heading >= 0 ? position.heading : null,
      );
    } catch (_) {
      // Keep direct Firestore tracking alive even if the API is unavailable.
    }
  }

  Future<String> _getUserCity(String userId) async {
    final userDoc = await _firestore.collection('users').doc(userId).get();
    final city = userDoc.data()?['city'];
    if (city is String && city.trim().isNotEmpty) {
      return city.trim();
    }
    return 'Unknown';
  }

  /// Computes a ~100 m grid tile ID and increments its user count.
  ///
  /// If the user moved to a different tile since the last tick the old tile's
  /// count is decremented first.
  Future<void> _updateCrowdTile(String userId, Position position) async {
    final tileId = _computeTileId(position.latitude, position.longitude);

    // If we moved tiles, decrement the previous one.
    if (_previousTileId != null && _previousTileId != tileId) {
      await _removeFromPreviousTile();
    }

    final tileRef = _firestore.collection('crowd_tiles').doc(tileId);

    await _firestore.runTransaction((tx) async {
      final snap = await tx.get(tileRef);

      if (snap.exists) {
        final data = snap.data()!;
        final List<dynamic> users =
            List<dynamic>.from(data['trackedUsers'] ?? []);

        if (!users.contains(userId)) {
          users.add(userId);
        }

        tx.update(tileRef, {
          'userCount': users.length,
          'trackedUsers': users,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      } else {
        // Compute center lat/lon from tileId for new tiles.
        final parts = tileId.split('_');
        final centerLat = int.parse(parts[0]) / 100.0;
        final centerLon = int.parse(parts[1]) / 100.0;

        tx.set(tileRef, {
          'lat': centerLat,
          'lon': centerLon,
          'userCount': 1,
          'opencvCount': 0,
          'densityLevel': 'LOW',
          'densityValue': 0.0,
          'trackedUsers': [userId],
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }
    });

    _previousTileId = tileId;
  }

  /// Removes the current user from [_previousTileId] and decrements its count.
  Future<void> _removeFromPreviousTile() async {
    if (_previousTileId == null) return;

    final userId = _auth.currentUser?.uid;
    if (userId == null) return;

    final tileRef = _firestore.collection('crowd_tiles').doc(_previousTileId);

    await _firestore.runTransaction((tx) async {
      final snap = await tx.get(tileRef);
      if (!snap.exists) return;

      final data = snap.data()!;
      final List<dynamic> users =
          List<dynamic>.from(data['trackedUsers'] ?? []);

      users.remove(userId);

      tx.update(tileRef, {
        'userCount': users.length,
        'trackedUsers': users,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });
  }

  /// ~100 m grid: multiply by 100 and round.
  ///
  /// At the equator 0.01 degrees ≈ 1.11 km, so 0.001 degrees ≈ 111 m.
  /// Rounding `lat * 100` and `lon * 100` gives cells of approximately
  /// 1.11 km × 1.11 km at the equator (shrinking with longitude at higher
  /// latitudes). For finer grids multiply by 1000 instead.
  String _computeTileId(double lat, double lon) {
    return '${(lat * 100).round()}_${(lon * 100).round()}';
  }

  /// Requests location permissions, returning `true` when granted.
  Future<bool> _ensurePermissions() async {
    bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) return false;

    LocationPermission permission = await Geolocator.checkPermission();

    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) return false;
    }

    if (permission == LocationPermission.deniedForever) return false;

    return true;
  }
}
