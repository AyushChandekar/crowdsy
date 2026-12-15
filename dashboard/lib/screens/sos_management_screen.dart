import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart' hide AuthProvider;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/sos_request.dart';
import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../theme.dart';
import '../widgets/skeleton.dart';
import '../widgets/status_chip.dart';

class SOSManagementScreen extends StatefulWidget {
  const SOSManagementScreen({super.key});

  @override
  State<SOSManagementScreen> createState() => _SOSManagementScreenState();
}

class _SOSManagementScreenState extends State<SOSManagementScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  StreamSubscription<List<SOSRequest>>? _sosSubscription;
  StreamSubscription<List<SOSRequest>>? _myRequestsSubscription;
  List<SOSRequest> _sosRequests = [];
  List<SOSRequest> _myRequests = [];
  final ApiService _apiService = ApiService();
  String _statusFilter = 'ALL';
  String _typeFilter = 'ALL';
  bool _isUpdating = false;

  // Role-based fields loaded from Firestore
  String _userRole = '';
  String _userServiceType = ''; // 'Fire' | 'Police' | 'Ambulance'
  bool _isVerifiedPSU = false;

  // Emergency numbers (India)
  static const Map<String, String> _emergencyNumbers = {
    'Police': '100',
    'Fire': '101',
    'Ambulance': '102',
    'Emergency': '112',
  };

  // Map serviceType → emergencyType so we can filter
  static const Map<String, String> _serviceToEmergency = {
    'Fire': 'FIRE',
    'Police': 'POLICE',
    'Ambulance': 'AMBULANCE',
  };

  static const List<String> _statusOptions = [
    'ALL', 'NEW', 'ACKNOWLEDGED', 'RESPONDING', 'RESOLVED',
  ];
  static const List<String> _typeOptions = [
    'ALL', 'POLICE', 'FIRE', 'AMBULANCE',
  ];

  @override
  void initState() {
    super.initState();
    // 4 tabs for responders/admin, 3 for citizens (hide SOS Log)
    final auth = Provider.of<AuthProvider>(context, listen: false);
    final isCitizen = auth.role == 'citizen';
    _tabController = TabController(length: isCitizen ? 3 : 4, vsync: this);
    _loadUserRoleAndListen();
  }

  /// Fetch user role + serviceType from Firestore, then start listening.
  Future<void> _loadUserRoleAndListen() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      _listenToSOS();
      return;
    }
    try {
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .get();
      if (doc.exists && mounted) {
        final data = doc.data()!;
        _userRole = data['role'] as String? ?? '';
        _userServiceType = data['serviceType'] as String? ?? '';
        _isVerifiedPSU = _userRole == 'publicService' &&
            data['verificationStatus'] == 'APPROVED';
      }
    } catch (_) {}
    _listenToSOS();
    _listenToMyRequests();
  }

  /// Poll of SOS requests raised by the current user (Rust backend).
  void _listenToMyRequests() {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    _myRequestsSubscription?.cancel();
    _myRequestsSubscription = pollStream(const Duration(seconds: 5), () async {
      final all = await _apiService.getSOSRequests();
      final list = all.where((r) => r.userId == uid).toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return list;
    }).listen((list) {
      if (!mounted) return;
      setState(() => _myRequests = list);
    }, onError: (e) => debugPrint('My requests error: $e'));
  }

  @override
  void dispose() {
    _tabController.dispose();
    _sosSubscription?.cancel();
    _myRequestsSubscription?.cancel();
    super.dispose();
  }

  void _listenToSOS() {
    _sosSubscription?.cancel();

    // Poll the Rust backend; the UI's PSU/emergency-type/status filters are
    // applied client-side (the backend enforces the same rules on writes).
    _sosSubscription = pollStream(const Duration(seconds: 5), () async {
      final all = await _apiService.getSOSRequests();

      // PSU users only see their own emergency type (as the old Firestore
      // rules enforced on reads).
      String? psuType;
      if (_isVerifiedPSU && _userServiceType.isNotEmpty) {
        final t = _serviceToEmergency[_userServiceType] ?? '';
        if (t.isNotEmpty) psuType = t;
      }

      final filtered = all.where((r) {
        if (psuType != null && r.emergencyType != psuType) return false;
        if (psuType == null &&
            _typeFilter != 'ALL' &&
            r.emergencyType != _typeFilter) {
          return false;
        }
        if (_statusFilter != 'ALL' && r.status != _statusFilter) return false;
        return true;
      }).toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return filtered;
    }).listen(
      (requests) {
        if (mounted) {
          setState(() => _sosRequests = requests);
        }
      },
      onError: (e) => debugPrint('SOS poll error: $e'),
    );
  }

  Future<void> _updateStatus(String sosId, String newStatus) async {
    setState(() => _isUpdating = true);
    try {
      // The backend validates the caller (admin / matching PSU) and records
      // the responder from the ID token.
      final ok = await _apiService.updateSOSStatus(sosId, newStatus);
      if (!ok) {
        throw ApiException('Status update rejected', 403);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Status updated to $newStatus'),
            backgroundColor: const Color(0xFF66BB6A),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: $e'),
            backgroundColor: const Color(0xFFEF5350),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isUpdating = false);
    }
  }

  Future<void> _makeCall(String number) async {
    final uri = Uri.parse('tel:$number');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    }
  }

  Future<void> _sendSMS(String number, String message) async {
    final uri = Uri.parse('sms:$number?body=${Uri.encodeComponent(message)}');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    }
  }

  /// Creates an in-app call request: saves to Firestore with the caller's
  /// location so the responder can see it when they accept.
  Future<void> _initiateCallRequest(String responderId, String responderName) async {
    final auth = Provider.of<AuthProvider>(context, listen: false);
    if (auth.user == null) return;

    // Get caller location
    Position? pos;
    try {
      LocationPermission perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm != LocationPermission.denied &&
          perm != LocationPermission.deniedForever) {
        pos = await Geolocator.getCurrentPosition();
      }
    } catch (_) {}

    final userName = (await FirebaseFirestore.instance
            .collection('users')
            .doc(auth.user!.uid)
            .get())
        .data()?['name'] ?? auth.user!.email ?? 'User';

    // Save call request
    await FirebaseFirestore.instance.collection('call_requests').add({
      'callerId': auth.user!.uid,
      'callerName': userName,
      'responderId': responderId,
      'responderName': responderName,
      'status': 'pending', // pending → accepted → ended
      if (pos != null) 'callerLat': pos.latitude,
      if (pos != null) 'callerLon': pos.longitude,
      'createdAt': FieldValue.serverTimestamp(),
    });

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Call request sent to $responderName. '
            '${pos != null ? "Your location has been shared." : ""}',
          ),
          backgroundColor: const Color(0xFF66BB6A),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  /// Creates an in-app chat with the responder. Auto-sends location as the
  /// first message.
  Future<void> _startChat(String responderId, String responderName) async {
    final auth = Provider.of<AuthProvider>(context, listen: false);
    if (auth.user == null) return;

    final uid = auth.user!.uid;
    final userName = ((await FirebaseFirestore.instance
                .collection('users')
                .doc(uid)
                .get())
            .data())?['name'] ??
        auth.user!.email ??
        'User';

    // Check if a chat already exists between these two
    final existing = await FirebaseFirestore.instance
        .collection('chats')
        .where('participants', arrayContains: uid)
        .get();

    String? chatId;
    for (final doc in existing.docs) {
      final data = doc.data() as Map<String, dynamic>?;
      final participants = data?['participants'] as List<dynamic>?;
      if (participants != null && participants.contains(responderId)) {
        chatId = doc.id;
        break;
      }
    }

    // Create new chat if none exists
    if (chatId == null) {
      final chatRef = await FirebaseFirestore.instance.collection('chats').add({
        'participants': [uid, responderId],
        'participantNames': {uid: userName, responderId: responderName},
        'createdAt': FieldValue.serverTimestamp(),
        'lastMessage': 'Location shared',
        'lastMessageAt': FieldValue.serverTimestamp(),
        'status': 'active',
        'callerLocationShared': true,
      });
      chatId = chatRef.id;

      // Auto-send location as first message
      Position? pos;
      try {
        LocationPermission perm = await Geolocator.checkPermission();
        if (perm == LocationPermission.denied) {
          perm = await Geolocator.requestPermission();
        }
        if (perm != LocationPermission.denied &&
            perm != LocationPermission.deniedForever) {
          pos = await Geolocator.getCurrentPosition();
        }
      } catch (_) {}

      await FirebaseFirestore.instance
          .collection('chats')
          .doc(chatId)
          .collection('messages')
          .add({
        'senderId': uid,
        'senderName': userName,
        'senderRole': auth.role,
        'text': pos != null
            ? 'My location: ${pos.latitude.toStringAsFixed(6)}, ${pos.longitude.toStringAsFixed(6)}'
            : 'I need help!',
        'type': pos != null ? 'location' : 'predefined',
        if (pos != null) 'lat': pos.latitude,
        if (pos != null) 'lon': pos.longitude,
        'createdAt': FieldValue.serverTimestamp(),
      });
    }

    if (mounted) {
      context.push('/chat/$chatId');
    }
  }

  /// Opens a chat between the current user (admin/PSU) and the person
  /// who raised a given SOS request.
  Future<void> _startChatWithSOSUser(SOSRequest sos) async {
    if (sos.userId.isEmpty) return;
    // Look up the requester's name
    String requesterName = 'Citizen';
    try {
      final userDoc = await FirebaseFirestore.instance
          .collection('users')
          .doc(sos.userId)
          .get();
      requesterName = userDoc.data()?['name'] as String? ?? requesterName;
    } catch (_) {}
    await _startChat(sos.userId, requesterName);
  }

  double _haversineDistance(
      double lat1, double lon1, double lat2, double lon2) {
    const R = 6371.0; // Earth radius in km
    final dLat = (lat2 - lat1) * pi / 180;
    final dLon = (lon2 - lon1) * pi / 180;
    final a = sin(dLat / 2) * sin(dLat / 2) +
        cos(lat1 * pi / 180) *
            cos(lat2 * pi / 180) *
            sin(dLon / 2) *
            sin(dLon / 2);
    return R * 2 * atan2(sqrt(a), sqrt(1 - a));
  }

  Future<void> _triggerSOS(String type) async {
    final auth = Provider.of<AuthProvider>(context, listen: false);
    if (auth.user == null) return;

    // Get user's current location
    LatLng? userLocation;
    try {
      LocationPermission perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Location permission required for SOS'),
              backgroundColor: Color(0xFFEF5350),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
        return;
      }
      final pos = await Geolocator.getCurrentPosition();
      userLocation = LatLng(pos.latitude, pos.longitude);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not get location: $e'),
            backgroundColor: const Color(0xFFEF5350),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }

    // Save SOS request via the Rust backend + find nearest servant
    try {
      await _apiService.createSos(
        emergencyType: type,
        lat: userLocation.latitude,
        lon: userLocation.longitude,
        city: '',
        status: 'NEW',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to send SOS: $e'),
            backgroundColor: const Color(0xFFEF5350),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }

    // Find nearest servant within 2.5 km (single where, filter client-side)
    final targetService = type == 'POLICE'
        ? 'Police'
        : type == 'FIRE'
            ? 'Fire'
            : 'Ambulance';

    String? nearestPhone;
    double nearestDist = double.infinity;

    try {
      final servantsSnap = await FirebaseFirestore.instance
          .collection('users')
          .where('role', isEqualTo: 'publicService')
          .get();

      for (final doc in servantsSnap.docs) {
        final data = doc.data();
        if (data['verificationStatus'] != 'APPROVED') continue;
        if (data['serviceType'] != targetService) continue;

        final sLat = (data['lat'] as num?)?.toDouble();
        final sLon = (data['lon'] as num?)?.toDouble();
        if (sLat != null && sLon != null) {
          final dist = _haversineDistance(
            userLocation.latitude, userLocation.longitude, sLat, sLon,
          );
          if (dist <= 2.5 && dist < nearestDist) {
            nearestDist = dist;
            nearestPhone = data['phone'] as String?;
          }
        }
      }
    } catch (e) {
      debugPrint('Error finding nearby servants: $e');
    }

    if (mounted) {
      // Call the emergency number
      final emergencyNum = type == 'POLICE'
          ? '100'
          : type == 'FIRE'
              ? '101'
              : '102';

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            nearestPhone != null
                ? 'SOS sent! Nearest ${type.toLowerCase()} is ${nearestDist.toStringAsFixed(1)} km away. Calling $emergencyNum...'
                : 'SOS sent! No nearby servant found. Calling $emergencyNum...',
          ),
          backgroundColor: const Color(0xFF66BB6A),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 4),
        ),
      );

      _makeCall(emergencyNum);
    }
  }

  Color _getEmergencyColor(String type) {
    switch (type.toUpperCase()) {
      case 'POLICE':
        return Colors.blue;
      case 'FIRE':
        return Colors.red;
      case 'AMBULANCE':
        return Colors.green;
      default:
        return Colors.grey;
    }
  }

  IconData _getEmergencyIcon(String type) {
    switch (type.toUpperCase()) {
      case 'POLICE':
        return Icons.local_police;
      case 'FIRE':
        return Icons.local_fire_department;
      case 'AMBULANCE':
        return Icons.local_hospital;
      default:
        return Icons.warning_rounded;
    }
  }

  String _formatDateTime(DateTime dt) {
    return '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year} '
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final auth = Provider.of<AuthProvider>(context);
    final isCitizen = auth.role == 'citizen';
    final isMobile = MediaQuery.sizeOf(context).width < 600;
    final padding = isMobile ? 16.0 : 24.0;

    return Padding(
      padding: EdgeInsets.all(padding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'SOS & Emergency',
            style: TextStyle(
              fontSize: isMobile ? 20 : 24,
              fontWeight: FontWeight.bold,
              color: context.palette.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Emergency services, verified responders & SOS requests',
            style: TextStyle(
              fontSize: isMobile ? 12 : 14,
              color: context.palette.textSecondary,
            ),
          ),
          const SizedBox(height: 16),

          // Department badge for verified PSU accounts
          if (_isVerifiedPSU) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: _getEmergencyColor(
                  _serviceToEmergency[_userServiceType] ?? '',
                ).withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: _getEmergencyColor(
                    _serviceToEmergency[_userServiceType] ?? '',
                  ).withValues(alpha: 0.4),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _getEmergencyIcon(
                        _serviceToEmergency[_userServiceType] ?? ''),
                    size: 14,
                    color: _getEmergencyColor(
                        _serviceToEmergency[_userServiceType] ?? ''),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '$_userServiceType Department · Verified',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: _getEmergencyColor(
                          _serviceToEmergency[_userServiceType] ?? ''),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],

          // Tabs
          Container(
            decoration: BoxDecoration(
              color: context.palette.panel,
              borderRadius: BorderRadius.circular(8),
            ),
            child: TabBar(
              controller: _tabController,
              indicatorColor: AppColors.accentTeal,
              indicatorWeight: 3,
              labelColor: context.palette.textPrimary,
              unselectedLabelColor: context.palette.textSecondary,
              isScrollable: isMobile,
              tabAlignment: isMobile ? TabAlignment.start : null,
              labelStyle: const TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 13,
              ),
              tabs: [
                const Tab(text: 'Emergency'),
                const Tab(text: 'Responders'),
                if (!isCitizen)
                  Tab(text: _isVerifiedPSU ? '$_userServiceType Log' : 'SOS Log'),
                const Tab(text: 'My Requests'),
              ],
            ),
          ),
          const SizedBox(height: 12),

          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildEmergencyTab(isMobile),
                _buildRespondersTab(isMobile),
                if (!isCitizen) _buildSOSLogTab(isMobile),
                _buildMyRequestsTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Tab 1: Emergency Numbers + Quick SOS ──

  Widget _buildEmergencyTab(bool isMobile) {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Quick SOS buttons
          Text(
            'Quick SOS',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: context.palette.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Tap to send SOS with your location and call the nearest responder',
            style: TextStyle(fontSize: 12, color: context.palette.textSecondary),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _sosButton('POLICE', Icons.local_police, Colors.blue),
              _sosButton('FIRE', Icons.local_fire_department, Colors.red),
              _sosButton(
                  'AMBULANCE', Icons.local_hospital, Colors.green),
            ],
          ),
          const SizedBox(height: 28),

          // Indian Emergency Numbers
          Text(
            'Emergency Numbers (India)',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: context.palette.textPrimary,
            ),
          ),
          const SizedBox(height: 12),
          ..._emergencyNumbers.entries.map((e) => _emergencyNumberTile(
                label: e.key,
                number: e.value,
                isMobile: isMobile,
              )),
        ],
      ),
    );
  }

  Widget _sosButton(String type, IconData icon, Color color) {
    return SizedBox(
      width: 150,
      height: 100,
      child: Card(
        color: color.withValues(alpha: 0.12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: color.withValues(alpha: 0.3)),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _triggerSOS(type),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: color, size: 32),
              const SizedBox(height: 6),
              Text(
                type,
                style: TextStyle(
                  color: color,
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _emergencyNumberTile({
    required String label,
    required String number,
    required bool isMobile,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: context.palette.panel,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: AppColors.accentTeal.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Icon(Icons.phone, color: AppColors.accentTeal, size: 20),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: context.palette.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  number,
                  style: TextStyle(
                    color: context.palette.textSecondary,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.call, color: Colors.green, size: 22),
            tooltip: 'Call $number',
            onPressed: () => _makeCall(number),
          ),
          IconButton(
            icon: const Icon(Icons.message, color: AppColors.accentTeal, size: 22),
            tooltip: 'SMS $number',
            onPressed: () => _sendSMS(
              number,
              'EMERGENCY: I need help! Please send assistance.',
            ),
          ),
        ],
      ),
    );
  }

  // ── Tab 2: Verified Public Servants ──

  Widget _buildRespondersTab(bool isMobile) {
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('users')
          .where('role', isEqualTo: 'publicService')
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const SkeletonResponderList(count: 5);
        }

        if (snapshot.hasError) {
          return Center(
            child: Text(
              'Error loading responders',
              style: TextStyle(color: context.palette.textSecondary),
            ),
          );
        }

        final docs = (snapshot.data?.docs ?? [])
            .where((d) =>
                (d.data() as Map<String, dynamic>)['verificationStatus'] ==
                'APPROVED')
            .toList();
        if (docs.isEmpty) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.shield_outlined,
                    size: 64, color: context.palette.textFaint),
                const SizedBox(height: 16),
                Text(
                  'No verified responders yet',
                  style: TextStyle(
                    fontSize: 16,
                    color: context.palette.textSecondary,
                  ),
                ),
              ],
            ),
          );
        }

        return ListView.builder(
          itemCount: docs.length,
          itemBuilder: (context, index) {
            final data = docs[index].data() as Map<String, dynamic>;
            final responderId = docs[index].id;
            final name = data['name'] ?? 'Unknown';
            final email = data['email'] ?? '';
            final serviceType = data['serviceType'] ?? '';
            final city = data['city'] ?? '';
            
            // IMPROVED: Use both AuthProvider and FirebaseAuth for safety
            final currentUid = Provider.of<AuthProvider>(context, listen: false).user?.uid 
                ?? FirebaseAuth.instance.currentUser?.uid;
            final isSelf = responderId == currentUid;

            final color = serviceType == 'Police'
                ? Colors.blue
                : serviceType == 'Fire'
                    ? Colors.red
                    : Colors.green;
            final icon = serviceType == 'Police'
                ? Icons.local_police
                : serviceType == 'Fire'
                    ? Icons.local_fire_department
                    : Icons.local_hospital;

            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: context.palette.panel,
                borderRadius: BorderRadius.circular(10),
                border: isSelf
                    ? Border.all(
                        color: AppColors.accentTeal.withValues(alpha: 0.4))
                    : null,
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(icon, color: color, size: 24),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              name,
                              style: TextStyle(
                                color: context.palette.textPrimary,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (isSelf) ...[  
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: AppColors.accentTeal
                                      .withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: const Text(
                                  'You',
                                  style: TextStyle(
                                      color: AppColors.accentTeal,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w600),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '$serviceType  |  $city',
                          style: TextStyle(
                            color: context.palette.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                        if (email.isNotEmpty)
                          Text(
                            email,
                            style: TextStyle(
                              color: context.palette.textSecondary,
                              fontSize: 11,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (!isSelf) ...[
                    IconButton(
                      icon: const Icon(Icons.call,
                          color: Colors.green, size: 22),
                      tooltip: 'Call (shares your location)',
                      onPressed: () =>
                          _initiateCallRequest(responderId, name),
                    ),
                    IconButton(
                      icon: const Icon(Icons.message,
                          color: AppColors.accentTeal, size: 22),
                      tooltip: 'Message',
                      onPressed: () => _startChat(responderId, name),
                    ),
                  ],
                ],
              ),
            );
          },
        );
      },
    );
  }

  // ── Tab 3: SOS Request Log ──

  Widget _buildSOSLogTab(bool isMobile) {
    return Column(
      children: [
        _buildFilterRow(isMobile),
        const SizedBox(height: 10),
        Expanded(child: _buildSOSList()),
      ],
    );
  }

  Widget _buildFilterRow(bool isMobile) {
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        _buildFilterDropdown(
          label: 'Status',
          value: _statusFilter,
          items: _statusOptions,
          onChanged: (val) {
            setState(() => _statusFilter = val ?? 'ALL');
            _listenToSOS();
          },
        ),
        // PSU users are locked to their department type — hide the type filter
        if (!_isVerifiedPSU)
          _buildFilterDropdown(
            label: 'Type',
            value: _typeFilter,
            items: _typeOptions,
            onChanged: (val) {
              setState(() => _typeFilter = val ?? 'ALL');
              _listenToSOS();
            },
          ),
        if (_statusFilter != 'ALL' || (!_isVerifiedPSU && _typeFilter != 'ALL'))
          TextButton.icon(
            onPressed: () {
              setState(() {
                _statusFilter = 'ALL';
                _typeFilter = 'ALL';
              });
              _listenToSOS();
            },
            icon: const Icon(Icons.clear_all, size: 18),
            label: const Text('Clear'),
            style:
                TextButton.styleFrom(foregroundColor: context.palette.textSecondary),
          ),
      ],
    );
  }

  Widget _buildFilterDropdown({
    required String label,
    required String value,
    required List<String> items,
    required ValueChanged<String?> onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: context.palette.panel,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: context.palette.border),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: value,
          dropdownColor: context.palette.panel,
          icon: Icon(Icons.arrow_drop_down, color: context.palette.textSecondary),
          items: items
              .map(
                (item) => DropdownMenuItem<String>(
                  value: item,
                  child: Text(
                    item == 'ALL' ? 'All $label' : item,
                    style:
                        TextStyle(color: context.palette.textSecondary, fontSize: 14),
                  ),
                ),
              )
              .toList(),
          onChanged: onChanged,
        ),
      ),
    );
  }

  Widget _buildSOSList() {
    if (_sosRequests.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check_circle_outline,
                size: 64, color: context.palette.textFaint),
            const SizedBox(height: 16),
            Text(
              'No SOS requests found',
              style: TextStyle(
                fontSize: 16,
                color: context.palette.textSecondary,
              ),
            ),
          ],
        ),
      );
    }

    return ListView.builder(
      itemCount: _sosRequests.length,
      itemBuilder: (context, index) {
        final sos = _sosRequests[index];
        final color = _getEmergencyColor(sos.emergencyType);
        final icon = _getEmergencyIcon(sos.emergencyType);
        
        final currentUid = Provider.of<AuthProvider>(context, listen: false).user?.uid 
            ?? FirebaseAuth.instance.currentUser?.uid;
        final isMatchingPSU = _isVerifiedPSU && 
            (_serviceToEmergency[_userServiceType]?.toUpperCase() == sos.emergencyType.toUpperCase());

        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: context.palette.panel,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, color: color, size: 20),
                  const SizedBox(width: 8),
                  Text(
                    sos.emergencyType,
                    style: TextStyle(
                      color: color,
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                  const Spacer(),
                  StatusChip(status: sos.status),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 16,
                runSpacing: 4,
                children: [
                  _infoItem(Icons.access_time, _formatDateTime(sos.createdAt)),
                  _infoItem(Icons.location_on_outlined,
                      '${sos.lat.toStringAsFixed(4)}, ${sos.lon.toStringAsFixed(4)}'),
                  if (sos.city.isNotEmpty)
                    _infoItem(Icons.location_city, sos.city),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  // View on map
                  OutlinedButton.icon(
                    onPressed: () => _showMapDialog(sos),
                    icon: const Icon(Icons.map_outlined, size: 16),
                    label: const Text('Map'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.accentTeal,
                      side: BorderSide(
                          color: AppColors.accentTeal.withValues(alpha: 0.3)),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      textStyle: const TextStyle(fontSize: 12),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // Status update (only if not resolved)
                  if (sos.status.toUpperCase() != 'RESOLVED') ...[  
                    _statusActionButton(sos),
                  ],
                  const SizedBox(width: 8),
                  // Message the person who raised the SOS
                  // (shown to admin and verified PSU)
                  if ((_userRole == 'admin' || isMatchingPSU) &&
                      sos.userId.isNotEmpty &&
                      sos.userId != currentUid) ...[  
                    OutlinedButton.icon(
                      onPressed: () => _startChatWithSOSUser(sos),
                      icon: const Icon(Icons.message_outlined, size: 16),
                      label: const Text('Message'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.accentTeal,
                        side: BorderSide(
                            color: AppColors.accentTeal.withValues(alpha: 0.3)),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 6),
                        textStyle: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _infoItem(IconData icon, String text) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: context.palette.textSecondary),
        const SizedBox(width: 4),
        Text(
          text,
          style: TextStyle(color: context.palette.textSecondary, fontSize: 12),
        ),
      ],
    );
  }

  Widget _statusActionButton(SOSRequest sos) {
    final nextStatus = sos.status.toUpperCase() == 'NEW'
        ? 'ACKNOWLEDGED'
        : sos.status.toUpperCase() == 'ACKNOWLEDGED'
            ? 'RESPONDING'
            : 'RESOLVED';

    // Determine if the current user can update this specific SOS.
    // Admin: always. Verified PSU: only if their serviceType maps to this emergencyType.
    final myEmergencyType =
        _isVerifiedPSU ? (_serviceToEmergency[_userServiceType] ?? '') : '';
    final canUpdate = _userRole == 'admin' ||
        (_isVerifiedPSU &&
            myEmergencyType.isNotEmpty &&
            sos.emergencyType.toUpperCase() == myEmergencyType);

    if (!canUpdate) return const SizedBox.shrink();

    return ElevatedButton(
      onPressed:
          _isUpdating ? null : () => _updateStatus(sos.sosId, nextStatus),
      style: ElevatedButton.styleFrom(
        backgroundColor: const Color(0xFF66BB6A),
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        textStyle: const TextStyle(fontSize: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      child: Text('Mark $nextStatus'),
    );
  }

  // ── My Requests tab: the current user's own submitted SOS ──

  Widget _buildMyRequestsTab() {
    if (_myRequests.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.inbox_rounded,
                size: 64, color: context.palette.textFaint),
            const SizedBox(height: 16),
            Text(
              'You have not raised any SOS requests',
              style: TextStyle(
                  fontSize: 16, color: context.palette.textSecondary),
            ),
            const SizedBox(height: 6),
            Text(
              'Use the Emergency tab to send an SOS',
              style:
                  TextStyle(fontSize: 12, color: context.palette.textSecondary),
            ),
          ],
        ),
      );
    }

    return ListView.builder(
      itemCount: _myRequests.length,
      itemBuilder: (context, index) {
        final sos = _myRequests[index];
        final color = _getEmergencyColor(sos.emergencyType);
        final icon = _getEmergencyIcon(sos.emergencyType);

        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: context.palette.panel,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: color.withValues(alpha: 0.25), width: 1),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, color: color, size: 20),
                  const SizedBox(width: 8),
                  Text(
                    sos.emergencyType,
                    style: TextStyle(
                        color: color,
                        fontWeight: FontWeight.w600,
                        fontSize: 14),
                  ),
                  const Spacer(),
                  StatusChip(status: sos.status),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 16,
                runSpacing: 4,
                children: [
                  _infoItem(
                      Icons.access_time, _formatDateTime(sos.createdAt)),
                  _infoItem(
                      Icons.location_on_outlined,
                      '${sos.lat.toStringAsFixed(4)}, '
                          '${sos.lon.toStringAsFixed(4)}'),
                  if (sos.city.isNotEmpty)
                    _infoItem(Icons.location_city, sos.city),
                ],
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () => _showMapDialog(sos),
                icon: const Icon(Icons.map_outlined, size: 16),
                label: const Text('View on Map'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.accentTeal,
                  side: BorderSide(
                      color: AppColors.accentTeal.withValues(alpha: 0.3)),
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 6),
                  textStyle: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
        );
      },
    );
  }


  void _showMapDialog(SOSRequest sos) {
    final sosLatLng = LatLng(sos.lat, sos.lon);
    final isMobile = MediaQuery.sizeOf(context).width < 600;

    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: context.palette.panel,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
        child: SizedBox(
          width: isMobile ? double.infinity : 520,
          height: isMobile ? 400 : 480,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Icon(
                      _getEmergencyIcon(sos.emergencyType),
                      color: _getEmergencyColor(sos.emergencyType),
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'SOS - ${sos.emergencyType}',
                        style: TextStyle(
                          color: context.palette.textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.close, color: context.palette.textSecondary),
                      onPressed: () => Navigator.of(ctx).pop(),
                      iconSize: 20,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ClipRRect(
                  borderRadius: const BorderRadius.only(
                    bottomLeft: Radius.circular(16),
                    bottomRight: Radius.circular(16),
                  ),
                  child: FlutterMap(
                    options: MapOptions(
                      initialCenter: sosLatLng,
                      initialZoom: 16,
                    ),
                    children: [
                      TileLayer(
                        urlTemplate:
                            'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                        userAgentPackageName: 'com.crowdsy.dashboard',
                      ),
                      MarkerLayer(
                        markers: [
                          Marker(
                            point: sosLatLng,
                            width: 40,
                            height: 40,
                            child: Icon(
                              Icons.location_on,
                              color:
                                  _getEmergencyColor(sos.emergencyType),
                              size: 40,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
