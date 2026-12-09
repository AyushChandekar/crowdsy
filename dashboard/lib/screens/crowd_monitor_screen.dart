import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import '../models/alert_broadcast.dart';
import '../models/crowd_tile.dart';
import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../services/location_tracking_service.dart';
import '../services/route_service.dart';

class CrowdMonitorScreen extends StatefulWidget {
  const CrowdMonitorScreen({super.key});

  @override
  State<CrowdMonitorScreen> createState() => _CrowdMonitorScreenState();
}

class _CrowdMonitorScreenState extends State<CrowdMonitorScreen> {
  final MapController _mapController = MapController();
  final ApiService _apiService = ApiService();
  final RouteService _routeService = RouteService();
  final ImagePicker _imagePicker = ImagePicker();

  // Pune center coordinates
  static const LatLng _puneCenter = LatLng(18.5204, 73.8567);
  static const double _defaultZoom = 13;

  bool _locatingUser = false;
  bool _isEstimatingCrowd = false;
  int _estimatingSeconds = 0;
  Timer? _estimatingTimer;

  // UI state
  bool _computingRoute = false;
  bool _isAlertExpanded = false;

  StreamSubscription<QuerySnapshot>? _alertSubscription;

  @override
  void initState() {
    super.initState();
    _setupAlertListener();

    // Sync with provider on load
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final tracking =
          Provider.of<LocationTrackingService>(context, listen: false);
      if (tracking.lastKnownLocation != null) {
        _mapController.move(tracking.lastKnownLocation!, _defaultZoom);
      }
    });
  }

  void _setupAlertListener() {
    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    if (authProvider.user != null) {
      _alertSubscription = FirebaseFirestore.instance
          .collection('user_alerts')
          .where('userId', isEqualTo: authProvider.user!.uid)
          .where('read', isEqualTo: false)
          .orderBy('timestamp', descending: true)
          .limit(1)
          .snapshots()
          .listen((snapshot) {
        if (snapshot.docs.isNotEmpty) {
          final alert = snapshot.docs.first.data();
          _showCrowdAlert(alert, snapshot.docs.first.reference);
        }
      }, onError: (error) {
        debugPrint('Firestore Alert Listen Error: $error');
      });
    }
  }

  void _showCrowdAlert(Map<String, dynamic> alert, DocumentReference docRef) {
    if (!mounted) return;

    final message = alert['message'] as String;
    final direction = alert['suggestedDirection'] as String?;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A2632),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(Icons.warning_amber_rounded, color: Colors.orangeAccent),
            const SizedBox(width: 12),
            const Text('Crowd Alert', style: TextStyle(color: Colors.white)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(message, style: const TextStyle(color: Colors.white70)),
            if (direction != null) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.orangeAccent.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.navigation_rounded,
                        color: Colors.orangeAccent, size: 20),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Suggested Direction: $direction',
                        style: const TextStyle(
                          color: Colors.orangeAccent,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              docRef.update({'read': true});
              Navigator.of(ctx).pop();
            },
            child: const Text('Dismiss'),
          ),
        ],
      ),
    );
  }

  Future<void> _startRoutingFlow() async {
    final tracking =
        Provider.of<LocationTrackingService>(context, listen: false);
    final auth = Provider.of<AuthProvider>(context, listen: false);

    // 1. Check for location, fetch if missing
    LatLng? location = tracking.lastKnownLocation;
    if (location == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Row(
            children: [
              SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white)),
              SizedBox(width: 12),
              Text('Fetching your current location...'),
            ],
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
      location = await tracking.fetchCurrentLocation(auth);
    }

    if (!mounted) return;

    if (location == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not get location fix. Please enable GPS.'),
          backgroundColor: Colors.redAccent,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    // 2. Set origin to current location and start picking destination
    tracking.setRoutingMode(true);
    tracking.setRoutePoints(location, null);
    tracking.setPickingDestination(true);
    tracking.setRouteResult(null);

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Tap on map to set destination'),
        duration: Duration(seconds: 4),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _computeRoute(List<CrowdTile> tiles, LatLng destination) async {
    final tracking =
        Provider.of<LocationTrackingService>(context, listen: false);
    if (tracking.originPoint == null) return;

    setState(() => _computingRoute = true);
    tracking.setRoutePoints(tracking.originPoint, destination);
    tracking.setPickingDestination(false);

    try {
      final result = await _routeService.computeRoute(
        origin: tracking.originPoint!,
        destination: destination,
        preference: 'safest',
        crowdTiles: tiles,
      );

      if (!mounted) return;
      setState(() => _computingRoute = false);
      tracking.setRouteResult(result);

      if (result.waypoints.isNotEmpty) {
        _mapController.fitCamera(
          CameraFit.bounds(
            bounds: LatLngBounds.fromPoints(result.waypoints),
            padding: const EdgeInsets.all(50),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _computingRoute = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Route failed: $e')),
      );
    }
  }

  void _cancelRouting() {
    Provider.of<LocationTrackingService>(context, listen: false)
        .setRoutingMode(false);
  }

  Future<void> _estimateCrowdCount() async {
    try {
      final XFile? image = await _imagePicker.pickImage(
        source: ImageSource.camera,
        imageQuality: 80, // Higher quality for better feature extraction
        maxWidth: 1600, // Larger source image for the backend to work with
        maxHeight: 1600,
      );

      if (image == null) return;

      setState(() {
        _isEstimatingCrowd = true;
        _estimatingSeconds = 0;
      });

      // Tick every second so the user sees progress
      _estimatingTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => _estimatingSeconds++);
      });

      final bytes = await image.readAsBytes();
      final result = await _apiService.estimateCrowd(bytes, image.name);

      if (!mounted) return;
      _estimatingTimer?.cancel();
      setState(() {
        _isEstimatingCrowd = false;
        _estimatingSeconds = 0;
      });

      // Use (as num).toInt() to safely handle both int and double JSON values.
      // Support both snake_case and camelCase for backward/forward compatibility.
      final int count = ((result['personCount'] as num?) ??
              (result['person_count'] as num?) ??
              0)
          .toInt();
      final List<dynamic> points =
          (result['points'] as List<dynamic>?) ?? <dynamic>[];

      _showCountResultDialog(image, count, points);
    } catch (e) {
      if (!mounted) return;
      _estimatingTimer?.cancel();
      setState(() {
        _isEstimatingCrowd = false;
        _estimatingSeconds = 0;
      });

      // Give a clear message when the ML backend is simply not reachable.
      final String mlUrl = _apiService.mlBaseUrl;
      final String errorMsg = e.toString().contains('Connection refused') ||
              e.toString().contains('SocketException') ||
              e.toString().contains('Failed host lookup')
          ? 'ML backend unreachable at $mlUrl.\n'
              'Android emulator: use 10.0.2.2 (set automatically).\n'
              'USB device: run adb reverse tcp:8000 tcp:8000.'
          : 'Crowd estimation failed: $e';

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(errorMsg),
          backgroundColor: Colors.red.shade700,
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 5),
        ),
      );
    }
  }

  void _showCountResultDialog(
      XFile imageFile, int count, List<dynamic> points) {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: const Color(0xFF1A2632),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Icon(Icons.people_alt_rounded,
                      color: Colors.blueAccent),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text(
                      'Crowd Detection',
                      style: TextStyle(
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
              const SizedBox(height: 16),
              // Detection depiction
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  constraints: const BoxConstraints(maxHeight: 400),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Image.file(
                        File(imageFile.path),
                        fit: BoxFit.contain,
                      ),
                      Positioned.fill(
                        child: CustomPaint(
                          painter: DetectionPainter(points: points),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                decoration: BoxDecoration(
                  color: Colors.blueAccent.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                      color: Colors.blueAccent.withValues(alpha: 0.3)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Text(
                      'Detected Count: ',
                      style: TextStyle(color: Colors.white70, fontSize: 16),
                    ),
                    Text(
                      '$count',
                      style: const TextStyle(
                        color: Colors.blueAccent,
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Green points represent detected persons',
                style: TextStyle(color: Colors.white38, fontSize: 11),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // Approximate offset for a 100m box in degrees
  // 1 degree latitude ~ 111,320 m, so 100m ~ 0.0009 degrees
  // 1 degree longitude at ~18.5N ~ 105,600 m, so 100m ~ 0.00095 degrees
  static const double _latOffset = 0.00045;
  static const double _lonOffset = 0.000475;

  Future<void> _fetchUserLocation() async {
    final tracking =
        Provider.of<LocationTrackingService>(context, listen: false);
    final auth = Provider.of<AuthProvider>(context, listen: false);

    setState(() => _locatingUser = true);
    try {
      final location = await tracking.fetchCurrentLocation(auth);
      if (!mounted) return;
      setState(() => _locatingUser = false);

      if (location != null) {
        _mapController.move(location, 15);
      }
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

  void _showAlertDetailDialog(AlertBroadcast alert) {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: const Color(0xFF1A2632),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.orangeAccent.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.campaign_rounded,
                          color: Colors.orangeAccent, size: 28),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Official Alert',
                            style: TextStyle(
                              color: Colors.orangeAccent,
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 1.2,
                            ),
                          ),
                          Text(
                            alert.title,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white54),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Text(
                  alert.message,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 24),
                Row(
                  children: [
                    _infoChip(Icons.location_city_rounded, alert.targetCity),
                    const SizedBox(width: 10),
                    _infoChip(Icons.person_rounded, alert.createdByName),
                  ],
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.blueAccent,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    child: const Text('Dismiss'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _infoChip(IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: Colors.white54),
          const SizedBox(width: 8),
          Text(
            label,
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
        ],
      ),
    );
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
                      child:
                          Icon(Icons.grid_view_rounded, color: color, size: 20),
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
                _tileInfoRow(
                    'Density Value', tile.densityValue.toStringAsFixed(2)),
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

  @override
  void dispose() {
    _alertSubscription?.cancel();
    _estimatingTimer?.cancel();
    _mapController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final authProvider = Provider.of<AuthProvider>(context);
    final trackingService = Provider.of<LocationTrackingService>(context);

    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance.collection('alerts').snapshots(),
      builder: (context, alertsSnapshot) {
        return StreamBuilder<QuerySnapshot>(
          stream:
              FirebaseFirestore.instance.collection('crowd_tiles').snapshots(),
          builder: (context, tileSnapshot) {
            if (tileSnapshot.hasError) {
              return Center(
                child: Text(
                  'Permission Denied: Unable to load crowd data.\nPlease check your Firestore Rules.',
                  textAlign: TextAlign.center,
                  style:
                      TextStyle(color: Colors.redAccent.withValues(alpha: 0.8)),
                ),
              );
            }
            return StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance
                  .collection('user_locations')
                  .snapshots(),
              builder: (context, userSnapshot) {
                if (userSnapshot.hasError) {
                  debugPrint('User Locations Error: ${userSnapshot.error}');
                }
                final tiles = tileSnapshot.hasData
                    ? tileSnapshot.data!.docs
                        .map((doc) => CrowdTile.fromFirestore(doc))
                        .toList()
                    : <CrowdTile>[];

                final userLocations = userSnapshot.hasData
                    ? userSnapshot.data!.docs
                        .map((doc) => doc.data() as Map<String, dynamic>? ?? {})
                        .toList()
                    : [];

                final broadcastAlerts = alertsSnapshot.hasData
                    ? alertsSnapshot.data!.docs
                        .map((doc) => AlertBroadcast.fromFirestore(doc))
                        .where(
                            (alert) => alert.lat != null && alert.lon != null)
                        .toList()
                    : <AlertBroadcast>[];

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
                        onTap: (tapPosition, point) {
                          if (trackingService.isRoutingMode &&
                              trackingService.pickingDestination) {
                            _computeRoute(tiles, point);
                          }
                        },
                      ),
                      children: [
                        TileLayer(
                          urlTemplate:
                              'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                          userAgentPackageName: 'com.crowdsy.dashboard',
                        ),
                        // Broadcast Alert Markers
                        MarkerLayer(
                          markers: broadcastAlerts.map((alert) {
                            return Marker(
                              point: LatLng(alert.lat!, alert.lon!),
                              width: 45,
                              height: 45,
                              child: GestureDetector(
                                onTap: () => _showAlertDetailDialog(alert),
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: Colors.orangeAccent
                                        .withValues(alpha: 0.2),
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                        color: Colors.orangeAccent, width: 2),
                                  ),
                                  child: const Icon(
                                    Icons.campaign_rounded,
                                    color: Colors.orangeAccent,
                                    size: 24,
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                        // Route Polyline
                        if (trackingService.routeResult != null)
                          PolylineLayer(
                            polylines: [
                              Polyline(
                                points: trackingService.routeResult!.waypoints,
                                strokeWidth: 5,
                                color: Colors.blueAccent,
                              ),
                            ],
                          ),

                        // Heat Map Visualization (using larger transparent circles)
                        if (trackingService.vizMode == 'heat')
                          CircleLayer(
                            circles: userLocations.map((loc) {
                              return CircleMarker(
                                point: LatLng(loc['lat'], loc['lon']),
                                radius: 30,
                                useRadiusInMeter: true,
                                color: Colors.redAccent.withValues(alpha: 0.15),
                              );
                            }).toList(),
                          ),

                        // Dot Notation Visualization
                        if (trackingService.vizMode == 'dots')
                          MarkerLayer(
                            markers: userLocations.map((loc) {
                              // Skip current user for clarity or show in different color
                              final isCurrentUser =
                                  loc['userId'] == authProvider.user?.uid;
                              return Marker(
                                point: LatLng(loc['lat'], loc['lon']),
                                width: 10,
                                height: 10,
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: isCurrentUser
                                        ? Colors.blueAccent
                                        : Colors.redAccent,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                        color: Colors.white, width: 1),
                                  ),
                                ),
                              );
                            }).toList(),
                          ),

                        // Colored rectangles for each crowd tile (Original Tiles)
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
                              borderStrokeWidth: 1.0,
                            );
                          }).toList(),
                        ),
                        // Markers for routing
                        if (trackingService.isRoutingMode)
                          MarkerLayer(
                            markers: [
                              if (trackingService.originPoint != null)
                                Marker(
                                  point: trackingService.originPoint!,
                                  width: 40,
                                  height: 40,
                                  child: const Icon(Icons.location_on,
                                      color: Colors.green, size: 30),
                                ),
                              if (trackingService.destinationPoint != null)
                                Marker(
                                  point: trackingService.destinationPoint!,
                                  width: 40,
                                  height: 40,
                                  child: const Icon(Icons.flag,
                                      color: Colors.red, size: 30),
                                ),
                            ],
                          ),
                        // User location marker
                        if (trackingService.lastKnownLocation != null)
                          MarkerLayer(
                            markers: [
                              Marker(
                                point: trackingService.lastKnownLocation!,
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
                                        color:
                                            _getDensityColor(tile.densityLevel),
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

                    // Crowd Alert Control Panel
                    Positioned(
                      top: 16,
                      right: 16,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 300),
                        curve: Curves.easeInOut,
                        width: _isAlertExpanded
                            ? 210
                            : 80, // Increased width slightly for breathing room
                        clipBehavior: Clip.antiAlias,
                        decoration: BoxDecoration(
                          color:
                              const Color(0xFF1A2632).withValues(alpha: 0.75),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: trackingService.isTracking
                                ? Colors.orangeAccent.withValues(alpha: 0.7)
                                : Colors.white10,
                            width: 2.5,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: trackingService.isTracking
                                  ? Colors.orangeAccent.withValues(alpha: 0.25)
                                  : Colors.black.withValues(alpha: 0.3),
                              blurRadius: 12,
                            ),
                          ],
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            InkWell(
                              onTap: () =>
                                  trackingService.toggleTracking(authProvider),
                              borderRadius: BorderRadius.circular(16),
                              child: SizedBox(
                                height: 48,
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    // Logo and Text Row
                                    FittedBox(
                                      fit: BoxFit.none,
                                      alignment: Alignment.centerLeft,
                                      child: SizedBox(
                                        width: 210,
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 14),
                                          child: Row(
                                            mainAxisAlignment: _isAlertExpanded
                                                ? MainAxisAlignment.start
                                                : MainAxisAlignment
                                                    .start, // Keep left aligned for smoother transition
                                            children: [
                                              Icon(
                                                Icons
                                                    .notifications_active_rounded,
                                                color:
                                                    trackingService.isTracking
                                                        ? Colors.orangeAccent
                                                        : Colors.white24,
                                                size: 24,
                                              ),
                                              if (_isAlertExpanded) ...[
                                                const SizedBox(width: 10),
                                                const Text(
                                                  'Visualization',
                                                  style: TextStyle(
                                                    color: Colors.white70,
                                                    fontWeight: FontWeight.bold,
                                                    fontSize: 14,
                                                  ),
                                                  maxLines: 1,
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                    // Arrow positioned independently
                                    Positioned(
                                      right: 8,
                                      child: GestureDetector(
                                        onTap: () => setState(() =>
                                            _isAlertExpanded =
                                                !_isAlertExpanded),
                                        behavior: HitTestBehavior.opaque,
                                        child: Container(
                                          padding: const EdgeInsets.all(
                                              8), // Larger tap target
                                          child: Icon(
                                            _isAlertExpanded
                                                ? Icons
                                                    .keyboard_arrow_up_rounded
                                                : Icons
                                                    .keyboard_arrow_down_rounded,
                                            color: Colors.white24,
                                            size: 18,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (_isAlertExpanded) ...[
                              Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(12, 0, 12, 12),
                                child: FittedBox(
                                  fit: BoxFit.none,
                                  alignment: Alignment.topLeft,
                                  child: SizedBox(
                                    width: 186, // 210 - padding
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Divider(
                                            color: Colors.white10, height: 8),
                                        const SizedBox(height: 8),
                                        Row(
                                          children: [
                                            Expanded(
                                                child: _vizButton(
                                                    'Heat',
                                                    'heat',
                                                    Icons.wb_sunny_rounded)),
                                            const SizedBox(width: 8),
                                            Expanded(
                                                child: _vizButton(
                                                    'Dots',
                                                    'dots',
                                                    Icons.grain_rounded)),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),

                    // Routing state banner (Picking/Computing)
                    if (trackingService.isRoutingMode &&
                        (trackingService.pickingDestination || _computingRoute))
                      Positioned(
                        top: 100, // Slightly more space from the top
                        left: 20,
                        right: 20,
                        child: Center(
                          child: Container(
                            constraints: const BoxConstraints(maxWidth: 400),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 12),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1A2632)
                                  .withValues(alpha: 0.95),
                              borderRadius: BorderRadius.circular(30),
                              border: Border.all(
                                  color:
                                      Colors.blueAccent.withValues(alpha: 0.5)),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.3),
                                  blurRadius: 8,
                                ),
                              ],
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: _computingRoute
                                      ? const CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.blueAccent)
                                      : const Icon(Icons.touch_app,
                                          color: Colors.blueAccent, size: 18),
                                ),
                                const SizedBox(width: 12),
                                Flexible(
                                  child: Text(
                                    _computingRoute
                                        ? 'Calculating safe route...'
                                        : 'Tap on map for destination',
                                    style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w500),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                IconButton(
                                  icon: const Icon(Icons.close,
                                      color: Colors.white70, size: 18),
                                  onPressed: _cancelRouting,
                                  constraints: const BoxConstraints(),
                                  padding: EdgeInsets.zero,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),

                    // Route summary and Cancel button (When route is shown)
                    if (trackingService.routeResult != null)
                      Positioned(
                        bottom: 24,
                        right: 80, // Avoid overlap with FAB
                        left: 16,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 10),
                          decoration: BoxDecoration(
                            color:
                                const Color(0xFF1A2632).withValues(alpha: 0.95),
                            borderRadius: BorderRadius.circular(12),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.4),
                                blurRadius: 10,
                              ),
                            ],
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.directions_walk,
                                  color: Colors.greenAccent, size: 20),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Safe Route Active',
                                      style: TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13),
                                    ),
                                    Text(
                                      '${(trackingService.routeResult!.totalDistanceMeters / 1000).toStringAsFixed(2)} km | ${trackingService.routeResult!.estimatedMinutes.toStringAsFixed(0)} min',
                                      style: TextStyle(
                                          color: Colors.white
                                              .withValues(alpha: 0.7),
                                          fontSize: 11),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.close,
                                    color: Colors.redAccent, size: 20),
                                onPressed: _cancelRouting,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(),
                              ),
                            ],
                          ),
                        ),
                      ),

                    // Crowd count and Location tracking controls
                    Positioned(
                      bottom: 90,
                      right: 16,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          // Route button
                          Container(
                            margin: const EdgeInsets.only(bottom: 12),
                            child: ElevatedButton.icon(
                              onPressed: trackingService.isRoutingMode
                                  ? _cancelRouting
                                  : _startRoutingFlow,
                              icon: Icon(
                                  trackingService.isRoutingMode
                                      ? Icons.close
                                      : Icons.route_rounded,
                                  size: 18),
                              label: Text(
                                  trackingService.isRoutingMode
                                      ? 'Stop'
                                      : 'Route',
                                  style: const TextStyle(fontSize: 12)),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF1A2632)
                                    .withValues(alpha: 0.75),
                                foregroundColor: trackingService.isRoutingMode
                                    ? Colors.redAccent
                                    : Colors.orangeAccent,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 16, vertical: 12),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                elevation: 0, // Lower elevation for glass look
                              ),
                            ),
                          ),

                          // Crowd count button
                          Container(
                            margin: const EdgeInsets.only(bottom: 12),
                            child: ElevatedButton.icon(
                              onPressed: _isEstimatingCrowd
                                  ? null
                                  : _estimateCrowdCount,
                              icon: _isEstimatingCrowd
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.blueAccent,
                                      ),
                                    )
                                  : const Icon(Icons.camera_alt_rounded,
                                      size: 18),
                              label: Text(
                                _isEstimatingCrowd
                                    ? 'Analysing… ${_estimatingSeconds}s'
                                    : 'Count',
                                style: const TextStyle(fontSize: 12),
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF1A2632)
                                    .withValues(alpha: 0.75),
                                foregroundColor: Colors.blueAccent,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 16, vertical: 12),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                elevation: 0,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    // My Location button
                    Positioned(
                      bottom: 24,
                      right: 16,
                      child: FloatingActionButton(
                        onPressed: _locatingUser ? null : _fetchUserLocation,
                        backgroundColor:
                            const Color(0xFF1A2632).withValues(alpha: 0.75),
                        elevation: 0,
                        child: _locatingUser
                            ? const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.blueAccent,
                                ),
                              )
                            : const Icon(Icons.my_location,
                                color: Colors.blueAccent),
                      ),
                    ),

                    // Loading indicator
                    if (tileSnapshot.connectionState == ConnectionState.waiting)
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
          },
        );
      },
    );
  }

  Widget _vizButton(String label, String mode, IconData icon) {
    final trackingService =
        Provider.of<LocationTrackingService>(context, listen: false);
    final isSelected = trackingService.vizMode == mode;
    return InkWell(
      onTap: () => trackingService.setVizMode(mode),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected
              ? Colors.blueAccent.withValues(alpha: 0.2)
              : Colors.white.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isSelected
                ? Colors.blueAccent.withValues(alpha: 0.5)
                : Colors.white10,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon,
                size: 14,
                color: isSelected ? Colors.blueAccent : Colors.white60),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  color: isSelected ? Colors.blueAccent : Colors.white60,
                  fontSize: 12,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                ),
                maxLines: 1,
                overflow: TextOverflow.clip,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class DetectionPainter extends CustomPainter {
  final List<dynamic> points;

  DetectionPainter({required this.points});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF66BB6A) // Green
      ..style = PaintingStyle.fill;

    final dotPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.5;

    for (final point in points) {
      if (point is List && point.length == 2) {
        // Points are normalized [0.0 to 1.0]
        final xNum = point[0] as num?;
        final yNum = point[1] as num?;

        if (xNum != null && yNum != null) {
          final double x = xNum.toDouble() * size.width;
          final double y = yNum.toDouble() * size.height;

          canvas.drawCircle(Offset(x, y), 1.2, paint);
          canvas.drawCircle(Offset(x, y), 1.2, dotPaint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
