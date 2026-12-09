import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../models/crowd_tile.dart';
import '../services/route_service.dart';

class SafeRouteScreen extends StatefulWidget {
  const SafeRouteScreen({super.key});

  @override
  State<SafeRouteScreen> createState() => _SafeRouteScreenState();
}

class _SafeRouteScreenState extends State<SafeRouteScreen> {
  final MapController _mapController = MapController();
  final RouteService _routeService = RouteService();

  final TextEditingController _originLatCtrl = TextEditingController();
  final TextEditingController _originLonCtrl = TextEditingController();
  final TextEditingController _destLatCtrl = TextEditingController();
  final TextEditingController _destLonCtrl = TextEditingController();

  static const LatLng _puneCenter = LatLng(18.5204, 73.8567);

  bool _useMyLocation = false;
  LatLng? _originPoint;
  LatLng? _destinationPoint;
  RouteResult? _routeResult;
  String _preference = 'nearest';
  bool _computing = false;
  bool _fetchingLocation = false;
  bool _settingDestinationByTap = false;

  // Approximate offset for crowd tile rectangles
  static const double _latOffset = 0.00045;
  static const double _lonOffset = 0.000475;

  @override
  void dispose() {
    _mapController.dispose();
    _originLatCtrl.dispose();
    _originLonCtrl.dispose();
    _destLatCtrl.dispose();
    _destLonCtrl.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Location
  // ---------------------------------------------------------------------------

  Future<void> _fetchMyLocation() async {
    setState(() => _fetchingLocation = true);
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

      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      );

      if (!mounted) return;
      final loc = LatLng(position.latitude, position.longitude);
      setState(() {
        _useMyLocation = true;
        _originPoint = loc;
        _originLatCtrl.text = position.latitude.toStringAsFixed(6);
        _originLonCtrl.text = position.longitude.toStringAsFixed(6);
        _fetchingLocation = false;
      });
      _mapController.move(loc, 15);
    } catch (e) {
      if (!mounted) return;
      setState(() => _fetchingLocation = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not get location: $e'),
          backgroundColor: Colors.red.shade700,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  void _parseOrigin() {
    final lat = double.tryParse(_originLatCtrl.text.trim());
    final lon = double.tryParse(_originLonCtrl.text.trim());
    if (lat != null && lon != null) {
      setState(() {
        _originPoint = LatLng(lat, lon);
        _useMyLocation = false;
        _routeResult = null;
      });
    }
  }

  void _parseDestination() {
    final lat = double.tryParse(_destLatCtrl.text.trim());
    final lon = double.tryParse(_destLonCtrl.text.trim());
    if (lat != null && lon != null) {
      setState(() {
        _destinationPoint = LatLng(lat, lon);
        _settingDestinationByTap = false;
        _routeResult = null;
      });
    }
  }

  void _onMapTap(TapPosition tapPosition, LatLng point) {
    if (_settingDestinationByTap) {
      setState(() {
        _destinationPoint = point;
        _destLatCtrl.text = point.latitude.toStringAsFixed(6);
        _destLonCtrl.text = point.longitude.toStringAsFixed(6);
        _settingDestinationByTap = false;
        _routeResult = null;
      });
    }
  }

  // ---------------------------------------------------------------------------
  // Route computation
  // ---------------------------------------------------------------------------

  Future<void> _computeRoute(List<CrowdTile> crowdTiles) async {
    if (_originPoint == null) {
      _showError('Please set an origin point');
      return;
    }
    if (_destinationPoint == null) {
      _showError('Please set a destination point');
      return;
    }

    setState(() => _computing = true);

    try {
      final result = await _routeService.computeRoute(
        origin: _originPoint!,
        destination: _destinationPoint!,
        preference: _preference,
        crowdTiles: crowdTiles,
      );

      if (!mounted) return;
      setState(() {
        _routeResult = result;
        _computing = false;
      });

      // Fit map to show the full route
      if (result.waypoints.length >= 2) {
        final bounds = LatLngBounds.fromPoints(result.waypoints);
        _mapController.fitCamera(
          CameraFit.bounds(
            bounds: bounds,
            padding: const EdgeInsets.all(60),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _computing = false);
      _showError('Route computation failed: $e');
    }
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Colors.red.shade700,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Crowd tile color
  // ---------------------------------------------------------------------------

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

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isMobile = screenWidth < 700;

    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance.collection('crowd_tiles').snapshots(),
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

        if (isMobile) {
          return _buildMobileLayout(tiles);
        }
        return _buildDesktopLayout(tiles);
      },
    );
  }

  // ---------------------------------------------------------------------------
  // Mobile layout: stacked vertically with bottom panel
  // ---------------------------------------------------------------------------

  Widget _buildMobileLayout(List<CrowdTile> tiles) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F1923),
      body: Column(
        children: [
          // Controls panel
          _buildControlsPanel(tiles, compact: true),

          // Map
          Expanded(child: _buildMap(tiles)),

          // Route info
          if (_routeResult != null) _buildRouteInfoPanel(),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Desktop layout: side panel + map
  // ---------------------------------------------------------------------------

  Widget _buildDesktopLayout(List<CrowdTile> tiles) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F1923),
      body: Row(
        children: [
          // Left panel
          SizedBox(
            width: 360,
            child: Column(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    child: _buildControlsPanel(tiles, compact: false),
                  ),
                ),
                if (_routeResult != null) _buildRouteInfoPanel(),
              ],
            ),
          ),
          const VerticalDivider(thickness: 1, width: 1),
          // Map
          Expanded(child: _buildMap(tiles)),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Controls panel
  // ---------------------------------------------------------------------------

  Widget _buildControlsPanel(List<CrowdTile> tiles, {required bool compact}) {
    return Container(
      color: const Color(0xFF1A2632),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Origin section
          Text(
            'ORIGIN',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.5),
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 1,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _fetchingLocation ? null : _fetchMyLocation,
                  icon: _fetchingLocation
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          Icons.my_location_rounded,
                          color: _useMyLocation
                              ? Colors.blueAccent
                              : Colors.white70,
                          size: 18,
                        ),
                  label: Text(
                    _useMyLocation ? 'Using GPS' : 'My Location',
                    style: TextStyle(
                      color:
                          _useMyLocation ? Colors.blueAccent : Colors.white70,
                      fontSize: 13,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(
                      color: _useMyLocation
                          ? Colors.blueAccent.withValues(alpha: 0.5)
                          : Colors.white24,
                    ),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _buildCoordField(_originLatCtrl, 'Lat', () {
                  _parseOrigin();
                }),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildCoordField(_originLonCtrl, 'Lon', () {
                  _parseOrigin();
                }),
              ),
            ],
          ),

          const SizedBox(height: 16),

          // Destination section
          Row(
            children: [
              Text(
                'DESTINATION',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.5),
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1,
                ),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: () {
                  setState(() {
                    _settingDestinationByTap = !_settingDestinationByTap;
                  });
                },
                icon: Icon(
                  Icons.touch_app_rounded,
                  size: 16,
                  color: _settingDestinationByTap
                      ? Colors.greenAccent
                      : Colors.white54,
                ),
                label: Text(
                  _settingDestinationByTap ? 'Tap map...' : 'Tap on map',
                  style: TextStyle(
                    fontSize: 11,
                    color: _settingDestinationByTap
                        ? Colors.greenAccent
                        : Colors.white54,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _buildCoordField(_destLatCtrl, 'Lat', () {
                  _parseDestination();
                }),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildCoordField(_destLonCtrl, 'Lon', () {
                  _parseDestination();
                }),
              ),
            ],
          ),

          const SizedBox(height: 16),

          // Preference toggle
          Text(
            'PREFERENCE',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.5),
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 1,
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<String>(
              segments: const [
                ButtonSegment(
                  value: 'nearest',
                  label: Text('Nearest', style: TextStyle(fontSize: 13)),
                  icon: Icon(Icons.speed_rounded, size: 18),
                ),
                ButtonSegment(
                  value: 'safest',
                  label: Text('Safest', style: TextStyle(fontSize: 13)),
                  icon: Icon(Icons.shield_rounded, size: 18),
                ),
              ],
              selected: {_preference},
              onSelectionChanged: (selected) {
                setState(() {
                  _preference = selected.first;
                  _routeResult = null;
                });
              },
              style: ButtonStyle(
                backgroundColor: WidgetStateProperty.resolveWith((states) {
                  if (states.contains(WidgetState.selected)) {
                    return _preference == 'nearest'
                        ? Colors.blueAccent.withValues(alpha: 0.2)
                        : Colors.greenAccent.withValues(alpha: 0.2);
                  }
                  return Colors.transparent;
                }),
              ),
            ),
          ),

          const SizedBox(height: 16),

          // Calculate button
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _computing ? null : () => _computeRoute(tiles),
              icon: _computing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.route_rounded, size: 20),
              label: Text(
                _computing ? 'Computing...' : 'Calculate Route',
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: _preference == 'nearest'
                    ? Colors.blueAccent
                    : Colors.green.shade600,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCoordField(
    TextEditingController controller,
    String hint,
    VoidCallback onChanged,
  ) {
    return TextField(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      style: const TextStyle(color: Colors.white, fontSize: 13),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.3)),
        filled: true,
        fillColor: const Color(0xFF0F1923),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Colors.blueAccent),
        ),
        isDense: true,
      ),
      onChanged: (_) => onChanged(),
      onSubmitted: (_) => onChanged(),
    );
  }

  // ---------------------------------------------------------------------------
  // Map
  // ---------------------------------------------------------------------------

  Widget _buildMap(List<CrowdTile> tiles) {
    final routeColor =
        _preference == 'nearest' ? Colors.blueAccent : Colors.green;

    return Stack(
      children: [
        FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            initialCenter: _originPoint ?? _puneCenter,
            initialZoom: 14,
            minZoom: 3,
            maxZoom: 18,
            onTap: _onMapTap,
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'com.crowdsy.dashboard',
            ),

            // Crowd density tiles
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
                  color: color.withValues(alpha: 0.2),
                  borderColor: color.withValues(alpha: 0.5),
                  borderStrokeWidth: 1,
                );
              }).toList(),
            ),

            // Route polyline
            if (_routeResult != null)
              PolylineLayer(
                polylines: [
                  Polyline(
                    points: _routeResult!.waypoints,
                    color: routeColor,
                    strokeWidth: 4,
                  ),
                ],
              ),

            // Markers
            MarkerLayer(
              markers: [
                if (_originPoint != null)
                  Marker(
                    point: _originPoint!,
                    width: 36,
                    height: 36,
                    child: Container(
                      decoration: BoxDecoration(
                        color: Colors.blueAccent.withValues(alpha: 0.2),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.blueAccent, width: 2),
                      ),
                      child: const Icon(
                        Icons.person_pin_circle_rounded,
                        color: Colors.blueAccent,
                        size: 22,
                      ),
                    ),
                  ),
                if (_destinationPoint != null)
                  Marker(
                    point: _destinationPoint!,
                    width: 36,
                    height: 36,
                    child: Container(
                      decoration: BoxDecoration(
                        color: Colors.red.withValues(alpha: 0.2),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.red, width: 2),
                      ),
                      child: const Icon(
                        Icons.flag_rounded,
                        color: Colors.red,
                        size: 22,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),

        // Tap-to-set indicator
        if (_settingDestinationByTap)
          Positioned(
            top: 16,
            left: 0,
            right: 0,
            child: Center(
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFF1A2632).withValues(alpha: 0.95),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: Colors.greenAccent.withValues(alpha: 0.4),
                  ),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.touch_app_rounded,
                      color: Colors.greenAccent,
                      size: 18,
                    ),
                    SizedBox(width: 8),
                    Text(
                      'Tap on the map to set destination',
                      style: TextStyle(
                        color: Colors.greenAccent,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Route info panel
  // ---------------------------------------------------------------------------

  Widget _buildRouteInfoPanel() {
    final result = _routeResult!;
    final distKm = result.totalDistanceMeters / 1000;
    final routeColor =
        _preference == 'nearest' ? Colors.blueAccent : Colors.green;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF1A2632),
        border: Border(
          top: BorderSide(color: routeColor.withValues(alpha: 0.3)),
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: routeColor.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              _preference == 'nearest'
                  ? Icons.speed_rounded
                  : Icons.shield_rounded,
              color: routeColor,
              size: 22,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _preference == 'nearest' ? 'Nearest Route' : 'Safest Route',
                  style: TextStyle(
                    color: routeColor,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${distKm.toStringAsFixed(2)} km',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Est. walking time',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.5),
                  fontSize: 11,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${result.estimatedMinutes.toStringAsFixed(0)} min',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
