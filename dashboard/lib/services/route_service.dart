import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../models/crowd_tile.dart';

class RouteResult {
  final List<LatLng> waypoints;
  final double totalDistanceMeters;
  final String preference;
  final double estimatedMinutes;

  const RouteResult({
    required this.waypoints,
    required this.totalDistanceMeters,
    required this.preference,
    required this.estimatedMinutes,
  });
}

/// Route computation using OSRM (Open Source Routing Machine) free API.
/// Routes follow actual roads/paths, not arbitrary grid lines.
///
/// For "safest" mode, if crowd tiles have RED/YELLOW zones, intermediate
/// waypoints are inserted to steer the route away from dense areas.
class RouteService {
  static const String _osrmBase = 'https://router.project-osrm.org';
  static const double _walkingSpeedKmH = 5.0; // 5.0 km/h is a standard average walking speed

  final http.Client _client;

  RouteService({http.Client? client}) : _client = client ?? http.Client();

  /// Compute a route from [origin] to [destination] following real roads.
  ///
  /// [preference]: "nearest" (shortest road route) or "safest" (avoids dense areas).
  /// [crowdTiles]: used in "safest" mode to identify areas to avoid.
  Future<RouteResult> computeRoute({
    required LatLng origin,
    required LatLng destination,
    required String preference,
    List<CrowdTile>? crowdTiles,
  }) async {
    try {
      if (preference.toLowerCase() == 'safest' &&
          crowdTiles != null &&
          crowdTiles.isNotEmpty) {
        return await _computeSafestRoute(
            origin, destination, crowdTiles, preference);
      }
      return await _computeOSRMRoute(origin, destination, preference);
    } catch (e) {
      // Fallback to straight line if OSRM is unavailable
      final dist =
          const Distance().as(LengthUnit.Meter, origin, destination);
      return RouteResult(
        waypoints: [origin, destination],
        totalDistanceMeters: dist,
        preference: preference,
        estimatedMinutes: (dist / 1000) / _walkingSpeedKmH * 60,
      );
    }
  }

  /// Call OSRM API for a walking route between coordinates.
  Future<RouteResult> _computeOSRMRoute(
    LatLng origin,
    LatLng destination,
    String preference, {
    List<LatLng>? viaPoints,
  }) async {
    // Build coordinate string: lon,lat;lon,lat;...
    final coords = StringBuffer(
        '${origin.longitude},${origin.latitude}');
    if (viaPoints != null) {
      for (final via in viaPoints) {
        coords.write(';${via.longitude},${via.latitude}');
      }
    }
    coords.write(';${destination.longitude},${destination.latitude}');

    final url = Uri.parse(
      '$_osrmBase/route/v1/foot/$coords'
      '?overview=full&geometries=geojson&steps=false',
    );

    final response = await _client.get(url).timeout(
      const Duration(seconds: 10),
    );

    if (response.statusCode != 200) {
      throw Exception('OSRM error: ${response.statusCode}');
    }

    final data = json.decode(response.body) as Map<String, dynamic>;
    if (data['code'] != 'Ok' ||
        (data['routes'] as List).isEmpty) {
      throw Exception('No route found');
    }

    final route = (data['routes'] as List).first as Map<String, dynamic>;
    final geometry =
        route['geometry'] as Map<String, dynamic>;
    final coordsList =
        (geometry['coordinates'] as List).cast<List<dynamic>>();

    final waypoints = coordsList
        .map((c) => LatLng(
              (c[1] as num).toDouble(),
              (c[0] as num).toDouble(),
            ))
        .toList();

    final distMeters = (route['distance'] as num).toDouble();
    
    // Use distance-based estimation for walking to ensure realism (standard 5 km/h)
    // instead of relying solely on OSRM duration which can vary by server profile.
    final calculatedMinutes = (distMeters / 1000) / _walkingSpeedKmH * 60;

    return RouteResult(
      waypoints: waypoints,
      totalDistanceMeters: distMeters,
      preference: preference,
      estimatedMinutes: calculatedMinutes,
    );
  }

  /// For "safest" mode: identify dangerous zones and add via-points to steer
  /// the route around them.
  Future<RouteResult> _computeSafestRoute(
    LatLng origin,
    LatLng destination,
    List<CrowdTile> crowdTiles,
    String preference,
  ) async {
    // Find dangerous tiles (RED/YELLOW incl. the LOW/MEDIUM/HIGH scheme)
    // near the straight-line path.
    final dangerousTiles = crowdTiles.where((t) {
      final level = t.densityLevel.toUpperCase();
      return level == 'RED' ||
          level == 'YELLOW' ||
          level == 'HIGH' ||
          level == 'MEDIUM';
    }).toList();

    if (dangerousTiles.isEmpty) {
      // No dangerous areas -- just use normal routing
      return _computeOSRMRoute(origin, destination, preference);
    }

    // Compute midpoint of the route
    final midLat = (origin.latitude + destination.latitude) / 2;
    final midLon = (origin.longitude + destination.longitude) / 2;

    // Find tiles that are near the straight-line path (within 500m)
    final nearPathDangerous = dangerousTiles.where((t) {
      final dist = const Distance()
          .as(LengthUnit.Meter, LatLng(midLat, midLon), LatLng(t.lat, t.lon));
      return dist < 500;
    }).toList();

    if (nearPathDangerous.isEmpty) {
      return _computeOSRMRoute(origin, destination, preference);
    }

    // Create a via-point that steers away from dangerous areas.
    // Compute the centroid of dangerous tiles, then offset perpendicular.
    double dangerCenterLat = 0, dangerCenterLon = 0;
    for (final t in nearPathDangerous) {
      dangerCenterLat += t.lat;
      dangerCenterLon += t.lon;
    }
    dangerCenterLat /= nearPathDangerous.length;
    dangerCenterLon /= nearPathDangerous.length;

    // Compute perpendicular offset from danger center relative to the route line
    final routeDx = destination.longitude - origin.longitude;
    final routeDy = destination.latitude - origin.latitude;
    final routeLen = sqrt(routeDx * routeDx + routeDy * routeDy);

    if (routeLen < 1e-8) {
      return _computeOSRMRoute(origin, destination, preference);
    }

    // Perpendicular direction (normalized)
    final perpDx = -routeDy / routeLen;
    final perpDy = routeDx / routeLen;

    // Determine which side of the route the danger is on
    final dangerOffsetX = dangerCenterLon - midLon;
    final dangerOffsetY = dangerCenterLat - midLat;
    final side = dangerOffsetX * perpDx + dangerOffsetY * perpDy;

    // Offset ~300m (in degrees, ~0.003) to the opposite side
    const offsetDeg = 0.003;
    final viaLat = midLat + (side > 0 ? -perpDy : perpDy) * offsetDeg * 3;
    final viaLon = midLon + (side > 0 ? -perpDx : perpDx) * offsetDeg * 3;

    return _computeOSRMRoute(
      origin,
      destination,
      preference,
      viaPoints: [LatLng(viaLat, viaLon)],
    );
  }

  void dispose() {
    _client.close();
  }
}
