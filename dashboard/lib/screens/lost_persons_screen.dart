import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart' hide AuthProvider;
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../models/lost_person_report.dart';
import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../theme.dart';
import '../widgets/skeleton.dart';

class LostPersonsScreen extends StatefulWidget {
  const LostPersonsScreen({super.key});

  @override
  State<LostPersonsScreen> createState() => _LostPersonsScreenState();
}

class _LostPersonsScreenState extends State<LostPersonsScreen> {
  bool _isProcessing = false;
  final ApiService _apiService = ApiService();

  // ---------------------------------------------------------------------------
  // Report form state
  // ---------------------------------------------------------------------------
  final _reportFormKey = GlobalKey<FormState>();
  final _reportNameCtrl = TextEditingController();
  final _reportDescCtrl = TextEditingController();
  final _reportCityCtrl = TextEditingController();
  Uint8List? _pickedImageBytes;
  bool _isSubmittingReport = false;

  // Polling subscriptions created once in initState. We cache the *data* (not
  // the Stream objects) because pollStream returns a single-subscription
  // stream: reusing the same instance across TabBarView rebuilds throws
  // "Bad state: Stream has already been listened to".
  StreamSubscription<List<LostPersonReport>>? _allReportsSub;
  StreamSubscription<List<LostPersonReport>>? _verifiedReportsSub;
  List<LostPersonReport> _allReports = [];
  List<LostPersonReport> _verifiedReports = [];
  bool _allReportsLoading = true;
  bool _verifiedReportsLoading = true;

  @override
  void initState() {
    super.initState();
    _allReportsSub = pollStream(
      const Duration(seconds: 10),
      () => _apiService.getLostPersons(),
    ).listen(
      (list) {
        if (!mounted) return;
        setState(() {
          _allReports = list;
          _allReportsLoading = false;
        });
      },
      onError: (e) {
        debugPrint('All reports error: $e');
        if (mounted) setState(() => _allReportsLoading = false);
      },
    );

    _verifiedReportsSub = pollStream(
      const Duration(seconds: 10),
      () => _apiService.getLostPersons(status: 'APPROVED'),
    ).listen(
      (list) {
        if (!mounted) return;
        setState(() {
          _verifiedReports = list;
          _verifiedReportsLoading = false;
        });
      },
      onError: (e) {
        debugPrint('Verified reports error: $e');
        if (mounted) setState(() => _verifiedReportsLoading = false);
      },
    );
  }

  @override
  void dispose() {
    _allReportsSub?.cancel();
    _verifiedReportsSub?.cancel();
    _reportNameCtrl.dispose();
    _reportDescCtrl.dispose();
    _reportCityCtrl.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Approve / Reject
  // ---------------------------------------------------------------------------
  Future<void> _approveReport(LostPersonReport report) async {
    final confirmed = await _showConfirmationDialog(
      title: 'Approve Report',
      message:
          'Are you sure you want to approve the report for "${report.name}"?',
      confirmLabel: 'Approve',
      confirmColor: const Color(0xFF66BB6A),
    );

    if (confirmed != true) return;

    setState(() => _isProcessing = true);
    try {
      // Backend: flips status to APPROVED, records approvedAt, broadcasts to
      // the reporter's city over FCM and notifies the reporter directly.
      final ok = await _apiService.approveLostPerson(report.reportId);
      if (!ok) throw ApiException('Approval rejected', 403);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Report for "${report.name}" approved successfully'),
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
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _rejectReport(LostPersonReport report) async {
    final confirmed = await _showConfirmationDialog(
      title: 'Reject Report',
      message:
          'Are you sure you want to reject the report for "${report.name}"?',
      confirmLabel: 'Reject',
      confirmColor: const Color(0xFFEF5350),
    );

    if (confirmed != true) return;

    setState(() => _isProcessing = true);
    try {
      final ok = await _apiService.rejectLostPerson(report.reportId);
      if (!ok) throw ApiException('Rejection failed', 403);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Report for "${report.name}" rejected'),
            backgroundColor: const Color(0xFFFFA726),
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
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  // ---------------------------------------------------------------------------
  // Report Lost Person
  // ---------------------------------------------------------------------------
  Future<void> _showReportDialog() async {
    _reportNameCtrl.clear();
    _reportDescCtrl.clear();
    _reportCityCtrl.clear();
    _pickedImageBytes = null;

    await showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return Dialog(
              backgroundColor: context.palette.panel,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Form(
                    key: _reportFormKey,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Report Lost Person',
                            style: TextStyle(
                                color: context.palette.textPrimary,
                                fontSize: 20,
                                fontWeight: FontWeight.bold)),
                        const SizedBox(height: 16),
                        TextFormField(
                          controller: _reportNameCtrl,
                          style: TextStyle(color: context.palette.textPrimary),
                          decoration: _inputDecoration(
                            context: ctx,
                            label: 'Person Name',
                            hint: 'Full name of the lost person',
                            icon: Icons.person_rounded,
                          ),
                          validator: (v) => (v == null || v.trim().isEmpty)
                              ? 'Name is required'
                              : null,
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _reportDescCtrl,
                          style: TextStyle(color: context.palette.textPrimary),
                          maxLines: 3,
                          decoration: _inputDecoration(
                            context: ctx,
                            label: 'Description',
                            hint: 'Age, clothing, last seen location...',
                            icon: Icons.description_rounded,
                            alignLabelWithHint: true,
                          ),
                          validator: (v) => (v == null || v.trim().isEmpty)
                              ? 'Description is required'
                              : null,
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _reportCityCtrl,
                          style: TextStyle(color: context.palette.textPrimary),
                          decoration: _inputDecoration(
                            context: ctx,
                            label: 'City',
                            hint: 'e.g., Pune',
                            icon: Icons.location_city_rounded,
                          ),
                          validator: (v) => (v == null || v.trim().isEmpty)
                              ? 'City is required'
                              : null,
                        ),
                        const SizedBox(height: 14),

                        // Image picker
                        GestureDetector(
                          onTap: () async {
                            final picker = ImagePicker();
                            final picked = await picker.pickImage(
                              source: ImageSource.gallery,
                              maxWidth: 400,
                              maxHeight: 400,
                              imageQuality: 50,
                            );
                            if (picked != null) {
                              final bytes = await picked.readAsBytes();
                              setDialogState(() {
                                _pickedImageBytes = bytes;
                              });
                            }
                          },
                          child: Container(
                            width: double.infinity,
                            height: 140,
                            decoration: BoxDecoration(
                              color: context.palette.pageBg,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: context.palette.border,
                              ),
                            ),
                            child: _pickedImageBytes != null
                                ? ClipRRect(
                                    borderRadius: BorderRadius.circular(10),
                                    child: Image.memory(
                                      _pickedImageBytes!,
                                      fit: BoxFit.cover,
                                      width: double.infinity,
                                      height: 140,
                                    ),
                                  )
                                : Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(Icons.add_a_photo_rounded,
                                          size: 36,
                                          color: context.palette.textFaint),
                                      const SizedBox(height: 8),
                                      Text(
                                        'Tap to pick image',
                                        style: TextStyle(
                                          color: context.palette.textSecondary,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ],
                                  ),
                          ),
                        ),
                        const SizedBox(height: 20),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton(
                              onPressed: () => Navigator.of(ctx).pop(),
                              child: Text('Cancel',
                                  style: TextStyle(
                                      color: context.palette.textSecondary)),
                            ),
                            const SizedBox(width: 8),
                            ElevatedButton.icon(
                              onPressed: _isSubmittingReport
                                  ? null
                                  : () => _submitReport(ctx, setDialogState),
                              icon: _isSubmittingReport
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2, color: Colors.white),
                                    )
                                  : const Icon(Icons.send, size: 16),
                              label: Text(_isSubmittingReport
                                  ? 'Submitting...'
                                  : 'Submit'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFFFFA726),
                                foregroundColor: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _submitReport(BuildContext dialogCtx,
      void Function(void Function()) setDialogState) async {
    if (!_reportFormKey.currentState!.validate()) return;

    setDialogState(() => _isSubmittingReport = true);

    try {
      final uid = FirebaseAuth.instance.currentUser?.uid ?? '';

      // Fetch reporter name from users collection
      String reporterName = 'Unknown';
      try {
        final userDoc =
            await FirebaseFirestore.instance.collection('users').doc(uid).get();
        reporterName = userDoc.data()?['name'] ?? 'Unknown';
      } catch (_) {}

      // Get current location
      double lat = 0.0;
      double lon = 0.0;
      try {
        LocationPermission perm = await Geolocator.checkPermission();
        if (perm == LocationPermission.denied) {
          perm = await Geolocator.requestPermission();
        }
        if (perm != LocationPermission.denied &&
            perm != LocationPermission.deniedForever) {
          final pos = await Geolocator.getCurrentPosition();
          lat = pos.latitude;
          lon = pos.longitude;
        }
      } catch (_) {}

      // Submit via the Rust backend — the image is stored in Supabase
      // Storage (public URL) instead of being embedded as base64.
      await _apiService.createLostPerson(
        name: _reportNameCtrl.text.trim(),
        description: _reportDescCtrl.text.trim(),
        city: _reportCityCtrl.text.trim(),
        lat: lat,
        lon: lon,
        reporterName: reporterName,
        imageBytes: _pickedImageBytes,
        imageFileName: 'report.jpg',
      );

      if (dialogCtx.mounted) {
        Navigator.of(dialogCtx).pop();
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Lost person report submitted successfully'),
            backgroundColor: Color(0xFF66BB6A),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error submitting report: $e'),
            backgroundColor: const Color(0xFFEF5350),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      _isSubmittingReport = false;
      _pickedImageBytes = null;
    }
  }

  // ---------------------------------------------------------------------------
  // Chat with reporter
  // ---------------------------------------------------------------------------
  Future<void> _startChatWithReporter(LostPersonReport report) async {
    final auth = Provider.of<AuthProvider>(context, listen: false);
    if (auth.user == null) return;

    final uid = auth.user!.uid;
    if (uid == report.reporterUserId) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('You cannot chat with yourself'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    // Fetch current user name
    final userName =
        (await FirebaseFirestore.instance.collection('users').doc(uid).get())
                .data()?['name'] ??
            auth.user!.email ??
            'User';

    // Fetch reporter name
    final responderName = report.reporterName.isNotEmpty
        ? report.reporterName
        : (await FirebaseFirestore.instance
                    .collection('users')
                    .doc(report.reporterUserId)
                    .get())
                .data()?['name'] ??
            'Reporter';

    // Check if a chat already exists between these two
    final existing = await FirebaseFirestore.instance
        .collection('chats')
        .where('participants', arrayContains: uid)
        .get();

    String? chatId;
    for (final doc in existing.docs) {
      final participants = doc['participants'] as List<dynamic>;
      if (participants.contains(report.reporterUserId)) {
        chatId = doc.id;
        break;
      }
    }

    // Create new chat if none exists
    if (chatId == null) {
      final chatRef = await FirebaseFirestore.instance.collection('chats').add({
        'participants': [uid, report.reporterUserId],
        'participantNames': {
          uid: userName,
          report.reporterUserId: responderName
        },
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
            : 'Regarding lost person: ${report.name}',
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

  // ---------------------------------------------------------------------------
  // Dialogs & helpers
  // ---------------------------------------------------------------------------
  Future<bool?> _showConfirmationDialog({
    required String title,
    required String message,
    required String confirmLabel,
    required Color confirmColor,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.palette.panel,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: Text(title,
            style: TextStyle(color: context.palette.textPrimary)),
        content: Text(
          message,
          style: TextStyle(color: context.palette.textPrimary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('Cancel',
                style: TextStyle(color: context.palette.textSecondary)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(backgroundColor: confirmColor),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusChip(String status) {
    Color chipColor;
    String label;
    switch (status) {
      case 'APPROVED':
        chipColor = const Color(0xFF66BB6A);
        label = 'Verified';
        break;
      case 'REJECTED':
        chipColor = const Color(0xFFEF5350);
        label = 'Rejected';
        break;
      case 'PENDING':
      default:
        chipColor = Colors.orange;
        label = 'Pending Verification';
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: chipColor.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: chipColor,
        ),
      ),
    );
  }

  InputDecoration _inputDecoration({
    required BuildContext context,
    required String label,
    required String hint,
    required IconData icon,
    bool alignLabelWithHint = false,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      labelStyle: TextStyle(color: context.palette.textSecondary),
      hintStyle: TextStyle(color: context.palette.textSecondary),
      prefixIcon: Icon(icon, color: context.palette.textSecondary),
      alignLabelWithHint: alignLabelWithHint,
      filled: true,
      fillColor: context.palette.pageBg,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: AppColors.accent, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: Colors.redAccent, width: 1.5),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: Colors.redAccent, width: 1.5),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    final userRole = Provider.of<AuthProvider>(context).role;
    final isAdmin = userRole == 'admin';
    final isMobile = MediaQuery.sizeOf(context).width < 600;
    final padding = isMobile ? 16.0 : 24.0;

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _showReportDialog,
          backgroundColor: const Color(0xFFFFA726),
          foregroundColor: Colors.white,
          icon: const Icon(Icons.person_search_rounded),
          label: const Text('Report Lost Person'),
        ),
        body: Padding(
          padding: EdgeInsets.all(padding),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Lost Persons Reports',
                style: TextStyle(
                  fontSize: isMobile ? 20 : 24,
                  fontWeight: FontWeight.bold,
                  color: context.palette.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Review and manage lost person reports',
                style: TextStyle(
                  fontSize: isMobile ? 12 : 14,
                  color: context.palette.textSecondary,
                ),
              ),
              const SizedBox(height: 20),
              Container(
                decoration: BoxDecoration(
                  color: context.palette.panel,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: TabBar(
                  indicatorColor: AppColors.accentTeal,
                  indicatorWeight: 3,
                  labelColor: context.palette.textPrimary,
                  unselectedLabelColor: context.palette.textSecondary,
                  labelStyle: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                  tabs: const [
                    Tab(
                      icon: Icon(Icons.list_alt_rounded, size: 18),
                      text: 'All Reports',
                    ),
                    Tab(
                      icon: Icon(Icons.check_circle_rounded, size: 18),
                      text: 'Verified Reports',
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Expanded(
                child: TabBarView(
                  children: [
                    _buildAllReportsTab(isAdmin),
                    _buildVerifiedTab(isAdmin),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Tabs
  // ---------------------------------------------------------------------------
  Widget _buildAllReportsTab(bool isAdmin) {
    if (_allReportsLoading) {
      return const SkeletonReportGrid(count: 6);
    }

    final reports = _allReports.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    if (reports.isEmpty) {
      return _buildEmptyState(
        icon: Icons.list_alt_rounded,
        message: 'No reports yet',
      );
    }
    return _buildReportsGrid(reports, isAdmin: isAdmin);
  }

  Widget _buildVerifiedTab(bool isAdmin) {
    if (_verifiedReportsLoading) {
      return const SkeletonReportGrid(count: 6);
    }

    final reports = _verifiedReports.toList()
      ..sort((a, b) => b.reportId.compareTo(a.reportId));

    if (reports.isEmpty) {
      return _buildEmptyState(
        icon: Icons.check_circle_outline,
        message: 'No verified reports',
      );
    }

    return _buildReportsGrid(reports, isAdmin: isAdmin);
  }

  Widget _buildEmptyState({required IconData icon, required String message}) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 64, color: context.palette.textFaint),
          const SizedBox(height: 16),
          Text(
            message,
            style: TextStyle(
              fontSize: 16,
              color: context.palette.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Grid & Card
  // ---------------------------------------------------------------------------
  Widget _buildReportsGrid(
    List<LostPersonReport> reports, {
    required bool isAdmin,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final crossAxisCount = constraints.maxWidth > 1000
            ? 3
            : constraints.maxWidth > 600
                ? 2
                : 1;

        return GridView.builder(
          padding: const EdgeInsets.only(
              bottom: 80), // Added padding to avoid FAB overlap
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            mainAxisSpacing: 16,
            crossAxisSpacing: 16,
            childAspectRatio:
                0.78, // Increased from 0.62 to reduce extra vertical space
          ),
          itemCount: reports.length,
          itemBuilder: (context, index) {
            return _buildReportCard(reports[index], isAdmin: isAdmin);
          },
        );
      },
    );
  }

  Future<void> _deleteReport(LostPersonReport report) async {
    final confirmed = await _showConfirmationDialog(
      title: 'Delete Report',
      message: 'Delete the report for "${report.name}"? This cannot be undone.',
      confirmLabel: 'Delete',
      confirmColor: const Color(0xFFEF5350),
    );
    if (confirmed != true) return;

    try {
      // Server enforces admin-or-reporter ownership.
      final ok = await _apiService.deleteLostPerson(report.reportId);
      if (!ok) throw ApiException('Delete rejected', 403);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Report deleted'),
            backgroundColor: Color(0xFFFFA726),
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
    }
  }

  Widget _buildReportCard(
    LostPersonReport report, {
    required bool isAdmin,
  }) {
    final auth = Provider.of<AuthProvider>(context, listen: false);
    final uid = auth.user?.uid ?? '';
    final showAdminActions = isAdmin && report.status == 'PENDING';
    final canDelete = isAdmin || report.reporterUserId == uid;

    return Card(
      color: context.palette.panel,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Image section
          Expanded(
            flex: 4,
            child: SizedBox(
              width: double.infinity,
              child: _buildReportImage(report.imageUrl),
            ),
          ),

          // Info section
          Expanded(
            flex: 5,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          report.name,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: context.palette.textPrimary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 4),
                      _buildStatusChip(report.status),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    report.description,
                    style: TextStyle(
                      fontSize: 12,
                      color: context.palette.textPrimary,
                      height: 1.3,
                    ),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Icon(Icons.location_city,
                          size: 12, color: context.palette.textSecondary),
                      const SizedBox(width: 3),
                      Expanded(
                        child: Text(
                          '${report.city}  |  ${report.lat.toStringAsFixed(3)}, ${report.lon.toStringAsFixed(3)}',
                          style: TextStyle(
                            fontSize: 11,
                            color: context.palette.textSecondary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  if (report.reporterName.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      'by ${report.reporterName}',
                      style: TextStyle(
                        fontSize: 11,
                        color: context.palette.textSecondary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],

                  const Spacer(),

                  // Action buttons row
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: () => _startChatWithReporter(report),
                          icon: const Icon(Icons.chat_rounded, size: 14),
                          label: const Text('Chat',
                              style: TextStyle(fontSize: 12)),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.accent,
                            foregroundColor: AppColors.onAccent,
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                        ),
                      ),
                      if (showAdminActions) ...[
                        const SizedBox(width: 4),
                        SizedBox(
                          width: 34,
                          height: 34,
                          child: IconButton(
                            onPressed: _isProcessing
                                ? null
                                : () => _approveReport(report),
                            icon: const Icon(Icons.check_rounded, size: 16),
                            color: const Color(0xFF66BB6A),
                            tooltip: 'Approve',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                            style: IconButton.styleFrom(
                              backgroundColor: const Color(0xFF66BB6A)
                                  .withValues(alpha: 0.15),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        SizedBox(
                          width: 34,
                          height: 34,
                          child: IconButton(
                            onPressed: _isProcessing
                                ? null
                                : () => _rejectReport(report),
                            icon: const Icon(Icons.close_rounded, size: 16),
                            color: const Color(0xFFEF5350),
                            tooltip: 'Reject',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                            style: IconButton.styleFrom(
                              backgroundColor: const Color(0xFFEF5350)
                                  .withValues(alpha: 0.15),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                          ),
                        ),
                      ],
                      if (canDelete) ...[
                        const SizedBox(width: 4),
                        SizedBox(
                          width: 34,
                          height: 34,
                          child: IconButton(
                            onPressed: _isProcessing
                                ? null
                                : () => _deleteReport(report),
                            icon: const Icon(Icons.delete_outline, size: 16),
                            color: Colors.red.shade300,
                            tooltip: 'Delete',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                            style: IconButton.styleFrom(
                              backgroundColor:
                                  Colors.red.withValues(alpha: 0.1),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Renders the report image. Supports base64 data URIs, network URLs,
  /// and a fallback placeholder.
  Widget _buildReportImage(String imageUrl) {
    if (imageUrl.startsWith('data:image')) {
      try {
        final parts = imageUrl.split(',');
        if (parts.length == 2) {
          final bytes = base64Decode(parts[1]);
          return Image.memory(
            Uint8List.fromList(bytes),
            fit: BoxFit.cover,
            errorBuilder: (context, error, stackTrace) => _imagePlaceholder(),
          );
        }
      } catch (_) {}
      return _imagePlaceholder();
    }

    if (imageUrl.isNotEmpty) {
      return Image.network(
        imageUrl,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) => _imagePlaceholder(),
      );
    }

    return _imagePlaceholder();
  }

  Widget _imagePlaceholder() {
    return Container(
      color: context.palette.panelAlt,
      child: Center(
        child: Icon(
          Icons.person_rounded,
          size: 56,
          color: context.palette.textFaint,
        ),
      ),
    );
  }
}
