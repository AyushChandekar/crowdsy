import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../models/crowd_tile.dart';
import '../services/location_service.dart';

class CrowdMonitorScreen extends StatefulWidget {
  const CrowdMonitorScreen({super.key});

  @override
  State<CrowdMonitorScreen> createState() => _CrowdMonitorScreenState();
}

class _CrowdMonitorScreenState extends State<CrowdMonitorScreen> {
  final MapController _mapController = MapController();
  final LocationService _locationService = LocationService();

  // Pune center coordinates
  static const LatLng _puneCenter = LatLng(18.5204, 73.8567);
  static const double _defaultZoom = 13;

  LatLng? _userLocation;
  bool _locatingUser = false;
  bool _isTrackingLocation = false;

  // Approximate offset for a 100m box in degrees
  // 1 degree latitude ~ 111,320 m, so 100m ~ 0.0009 degrees
  // 1 degree longitude at ~18.5N ~ 105,600 m, so 100m ~ 0.00095 degrees
  static const double _latOffset = 0.00045;
  static const double _lonOffset = 0.000475;

  Future<void> _fetchUserLocation() async {
    setState(() => _locatingUser = true);
    try {
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          throw Exception('Location permission denied');
        }
      }
      if (permission == LocationPermission.deniedForever) {
        throw Exception('Location permission permanently denied');
      }

      final position = await Geolocator.getCurrentPosition();
      final location = LatLng(position.latitude, position.longitude);

      if (!mounted) return;
      setState(() {
        _userLocation = location;
        _locatingUser = false;
      });
      _mapController.move(location, 15);
    } catch (e) {
      if (!mounted) return;
      setState(() => _locatingUser = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not get location: $e'),
          backgroundColor: Colors.red.shade700,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Color _getDensityColor(String level) {
    switch (level.toUpperCase()) {
      case 'GREEN':
      case 'LOW':
        return Colors.green;
      case 'YELLOW':
      case 'MEDIUM':
      case 'MODERATE':
        return Colors.yellow;
      case 'RED':
      case 'HIGH':
      case 'CRITICAL':
        return Colors.red;
      default:
        return Colors.blue;
    }
  }

  String _formatTime(DateTime dateTime) {
    final now = DateTime.now();
    final diff = now.difference(dateTime);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${dateTime.day.toString().padLeft(2, '0')}/${dateTime.month.toString().padLeft(2, '0')}/${dateTime.year} '
        '${dateTime.hour.toString().padLeft(2, '0')}:${dateTime.minute.toString().padLeft(2, '0')}';
  }

  void _showTileDetailDialog(CrowdTile tile) {
    final color = _getDensityColor(tile.densityLevel);

    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: const Color(0xFF1A2632),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(Icons.grid_view_rounded,
                          color: color, size: 20),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Zone Details',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white70),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                _tileInfoRow('Tile ID', tile.tileId),
                _tileInfoRow('User Count', tile.userCount.toString()),
                _tileInfoRow('Density Value',
                    tile.densityValue.toStringAsFixed(2)),
                _tileInfoRow('Density Level', tile.densityLevel),
                _tileInfoRow('OpenCV Count', tile.opencvCount.toString()),
                _tileInfoRow(
                  'Location',
                  '${tile.lat.toStringAsFixed(5)}, ${tile.lon.toStringAsFixed(5)}',
                ),
                _tileInfoRow('Updated At', _formatTime(tile.updatedAt)),
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: color.withValues(alpha: 0.3)),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Density: ${tile.densityLevel.toUpperCase()}',
                        style: TextStyle(
                          color: color,
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tileInfoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                color: Colors.white.withValues(alpha: 0.5),
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 13,
                color: Colors.white,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _toggleTracking(bool value) async {
    if (value) {
      final started = await _locationService.startTracking();
      if (!mounted) return;
      if (started) {
        setState(() => _isTrackingLocation = true);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Could not start location tracking. Check permissions.'),
            backgroundColor: Colors.red.shade700,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } else {
      await _locationService.stopTracking();
      if (!mounted) return;
      setState(() => _isTrackingLocation = false);
    }
  }

  @override
  void dispose() {
    _mapController.dispose();
    if (_isTrackingLocation) {
      _locationService.stopTracking();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot>(
      stream:
          FirebaseFirestore.instance.collection('crowd_tiles').snapshots(),
      builder: (context, snapshot) {
        final tiles = snapshot.hasData
            ? snapshot.data!.docs
                .map((doc) {
                  try {
                    return CrowdTile.fromFirestore(doc);
                  } catch (_) {
                    return null;
                  }
                })
                .whereType<CrowdTile>()
                .where((tile) => tile.userCount > 0 || tile.opencvCount > 0)
                .toList()
            : <CrowdTile>[];

        return Stack(
          children: [
            // Full-page map
            FlutterMap(
              mapController: _mapController,
              options: MapOptions(
                initialCenter: _puneCenter,
                initialZoom: _defaultZoom,
                minZoom: 3,
                maxZoom: 18,
              ),
              children: [
                TileLayer(
                  urlTemplate:
                      'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName: 'com.crowdsy.dashboard',
                ),
                // Colored rectangles for each crowd tile
                PolygonLayer(
                  polygons: tiles.map((tile) {
                    final color = _getDensityColor(tile.densityLevel);
                    final center = LatLng(tile.lat, tile.lon);
                    final points = [
                      LatLng(center.latitude - _latOffset,
                          center.longitude - _lonOffset),
                      LatLng(center.latitude - _latOffset,
                          center.longitude + _lonOffset),
                      LatLng(center.latitude + _latOffset,
                          center.longitude + _lonOffset),
                      LatLng(center.latitude + _latOffset,
                          center.longitude - _lonOffset),
                    ];
                    return Polygon(
                      points: points,
                      color: color.withValues(alpha: 0.3),
                      borderColor: color.withValues(alpha: 0.7),
                      borderStrokeWidth: 1.5,
                    );
                  }).toList(),
                ),
                // User location marker
                if (_userLocation != null)
                  MarkerLayer(
                    markers: [
                      Marker(
                        point: _userLocation!,
                        width: 30,
                        height: 30,
                        child: const Icon(
                          Icons.my_location,
                          color: Colors.blueAccent,
                          size: 28,
                        ),
                      ),
                    ],
                  ),
                // Invisible markers on top of each rectangle for tap detection
                MarkerLayer(
                  markers: tiles.map((tile) {
                    return Marker(
                      point: LatLng(tile.lat, tile.lon),
                      width: 30,
                      height: 30,
                      child: GestureDetector(
                        onTap: () => _showTileDetailDialog(tile),
                        child: Container(
                          decoration: BoxDecoration(
                            color: _getDensityColor(tile.densityLevel)
                                .withValues(alpha: 0.01),
                            shape: BoxShape.circle,
                          ),
                          child: Center(
                            child: Text(
                              '${tile.userCount}',
                              style: TextStyle(
                                color: _getDensityColor(tile.densityLevel),
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                shadows: const [
                                  Shadow(
                                    blurRadius: 3,
                                    color: Colors.black,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),

            // Legend in top-right corner
            Positioned(
              top: 16,
              right: 16,
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF1A2632).withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.3),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Crowd Density',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 8),
                    _legendItem(Colors.green, 'Low (Green)'),
                    const SizedBox(height: 4),
                    _legendItem(Colors.yellow, 'Moderate (Yellow)'),
                    const SizedBox(height: 4),
                    _legendItem(Colors.red, 'High (Red)'),
                    if (tiles.isNotEmpty) ...[
                      const Divider(height: 16),
                      Text(
                        '${tiles.length} active zones',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.5),
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),

            // Location tracking toggle
            Positioned(
              bottom: 90,
              right: 16,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFF1A2632).withValues(alpha: 0.95),
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.3),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _isTrackingLocation
                          ? Icons.location_on_rounded
                          : Icons.location_off_rounded,
                      color: _isTrackingLocation
                          ? Colors.greenAccent
                          : Colors.white54,
                      size: 18,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Track',
                      style: TextStyle(
                        color: _isTrackingLocation
                            ? Colors.greenAccent
                            : Colors.white54,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(width: 4),
                    SizedBox(
                      height: 24,
                      child: Switch(
                        value: _isTrackingLocation,
                        onChanged: _toggleTracking,
                        activeThumbColor: Colors.greenAccent,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Sharing location banner
            if (_isTrackingLocation)
              Positioned(
                bottom: 24,
                left: 16,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.green.shade800.withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.3),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.share_location_rounded,
                        color: Colors.greenAccent,
                        size: 16,
                      ),
                      SizedBox(width: 6),
                      Text(
                        '\uD83D\uDCCD Sharing location',
                        style: TextStyle(
                          color: Colors.greenAccent,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

            // My Location button
            Positioned(
              bottom: 24,
              right: 16,
              child: FloatingActionButton(
                onPressed: _locatingUser ? null : _fetchUserLocation,
                backgroundColor: const Color(0xFF1A2632),
                child: _locatingUser
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.blueAccent,
                        ),
                      )
                    : const Icon(Icons.my_location, color: Colors.blueAccent),
              ),
            ),

            // Loading indicator
            if (snapshot.connectionState == ConnectionState.waiting)
              const Positioned(
                top: 16,
                left: 16,
                child: Card(
                  color: Color(0xFF1A2632),
                  child: Padding(
                    padding: EdgeInsets.all(12),
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _legendItem(Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 16,
          height: 16,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.3),
            border: Border.all(color: color.withValues(alpha: 0.7), width: 1.5),
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          label,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.8),
            fontSize: 12,
          ),
        ),
      ],
    );
  }
}
