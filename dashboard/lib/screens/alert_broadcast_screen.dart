import 'package:firebase_auth/firebase_auth.dart' hide AuthProvider;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import '../models/alert_broadcast.dart';
import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../theme.dart';
import '../widgets/skeleton.dart';

class AlertBroadcastScreen extends StatefulWidget {
  const AlertBroadcastScreen({super.key});

  @override
  State<AlertBroadcastScreen> createState() => _AlertBroadcastScreenState();
}

class _AlertBroadcastScreenState extends State<AlertBroadcastScreen> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _messageController = TextEditingController();
  final _cityController = TextEditingController();
  LatLng? _selectedLocation;
  bool _isSending = false;
  final ApiService _apiService = ApiService();

  @override
  void dispose() {
    _titleController.dispose();
    _messageController.dispose();
    _cityController.dispose();
    super.dispose();
  }

  Future<void> _pickLocationOnMap() async {
    final LatLng? result = await showDialog<LatLng>(
      context: context,
      builder: (ctx) {
        LatLng? tempLocation =
            _selectedLocation ?? const LatLng(18.5204, 73.8567); // Pune default
        return Dialog(
          backgroundColor: context.palette.panel,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    const Icon(Icons.map_rounded, color: AppColors.accentTeal),
                    const SizedBox(width: 12),
                    Text(
                      'Select Location',
                      style: TextStyle(
                        color: context.palette.textPrimary,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      icon: Icon(Icons.close,
                          color: context.palette.textSecondary),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
              ),
              SizedBox(
                height: 400,
                width: 500,
                child: StatefulBuilder(
                  builder: (context, setDialogState) {
                    return FlutterMap(
                      options: MapOptions(
                        initialCenter: tempLocation!,
                        initialZoom: 13,
                        onTap: (tapPosition, point) {
                          setDialogState(() => tempLocation = point);
                        },
                      ),
                      children: [
                        TileLayer(
                          urlTemplate:
                              'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                          userAgentPackageName: 'com.crowdsy.dashboard',
                        ),
                        if (tempLocation != null)
                          MarkerLayer(
                            markers: [
                              Marker(
                                point: tempLocation!,
                                width: 40,
                                height: 40,
                                child: const Icon(Icons.location_on,
                                    color: Colors.red, size: 30),
                              ),
                            ],
                          ),
                      ],
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: Text('Cancel',
                          style:
                              TextStyle(color: context.palette.textSecondary)),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: () => Navigator.of(ctx).pop(tempLocation),
                      style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.accent),
                      child: const Text('Confirm Location'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );

    if (result != null) {
      setState(() => _selectedLocation = result);
    }
  }

  Future<void> _sendBroadcast() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSending = true);

    try {
      // Backend: admin-only check, stores creator from the ID token, then
      // pushes to the city's FCM topic.
      await _apiService.broadcastAlert(
        title: _titleController.text.trim(),
        message: _messageController.text.trim(),
        city: _cityController.text.trim(),
        lat: _selectedLocation?.latitude,
        lon: _selectedLocation?.longitude,
      );

      if (mounted) {
        _titleController.clear();
        _messageController.clear();
        _cityController.clear();
        setState(() => _selectedLocation = null);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Alert broadcast sent successfully'),
            backgroundColor: Color(0xFF66BB6A),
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
      if (mounted) setState(() => _isSending = false);
    }
  }

  Future<void> _editAlert(AlertBroadcast alert) async {
    final editTitleCtrl = TextEditingController(text: alert.title);
    final editMsgCtrl = TextEditingController(text: alert.message);
    final editCityCtrl = TextEditingController(text: alert.targetCity);
    LatLng? editLocation = alert.lat != null && alert.lon != null
        ? LatLng(alert.lat!, alert.lon!)
        : null;
    final editFormKey = GlobalKey<FormState>();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setDialogState) {
        return Dialog(
          backgroundColor: context.palette.panel,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Form(
                key: editFormKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Edit Alert',
                        style: TextStyle(
                            color: context.palette.textPrimary,
                            fontSize: 20,
                            fontWeight: FontWeight.bold)),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: editTitleCtrl,
                      style: TextStyle(color: context.palette.textPrimary),
                      decoration: _inputDecoration(
                        context: ctx,
                        label: 'Title',
                        hint: 'Alert title',
                        icon: Icons.title_rounded,
                      ),
                      validator: (v) =>
                          (v == null || v.trim().isEmpty) ? 'Required' : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: editMsgCtrl,
                      style: TextStyle(color: context.palette.textPrimary),
                      maxLines: 2,
                      decoration: _inputDecoration(
                        context: ctx,
                        label: 'Message',
                        hint: 'Alert message',
                        icon: Icons.message_rounded,
                        alignLabelWithHint: true,
                      ),
                      validator: (v) =>
                          (v == null || v.trim().isEmpty) ? 'Required' : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: editCityCtrl,
                      style: TextStyle(color: context.palette.textPrimary),
                      decoration: _inputDecoration(
                        context: ctx,
                        label: 'Target City',
                        hint: 'e.g., Pune',
                        icon: Icons.location_city_rounded,
                      ),
                      validator: (v) =>
                          (v == null || v.trim().isEmpty) ? 'Required' : null,
                    ),
                    const SizedBox(height: 16),
                    // Location Picker for Edit
                    InkWell(
                      onTap: () async {
                        final LatLng? result = await showDialog<LatLng>(
                          context: context,
                          builder: (ctx) {
                            LatLng? tempLocation =
                                editLocation ?? const LatLng(18.5204, 73.8567);
                            return Dialog(
                              backgroundColor: context.palette.panel,
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16)),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.all(16),
                                    child: Row(
                                      children: [
                                        const Icon(Icons.map_rounded,
                                            color: AppColors.accentTeal),
                                        const SizedBox(width: 12),
                                        Text('Select Location',
                                            style: TextStyle(
                                                color:
                                                    context.palette.textPrimary,
                                                fontSize: 18,
                                                fontWeight: FontWeight.bold)),
                                        const Spacer(),
                                        IconButton(
                                            icon: Icon(Icons.close,
                                                color: context
                                                    .palette.textSecondary),
                                            onPressed: () =>
                                                Navigator.of(ctx).pop()),
                                      ],
                                    ),
                                  ),
                                  SizedBox(
                                    height: 300,
                                    width: 400,
                                    child: StatefulBuilder(
                                      builder: (context, setMapState) {
                                        return FlutterMap(
                                          options: MapOptions(
                                            initialCenter: tempLocation!,
                                            initialZoom: 13,
                                            onTap: (tapPos, pt) => setMapState(
                                                () => tempLocation = pt),
                                          ),
                                          children: [
                                            TileLayer(
                                                urlTemplate:
                                                    'https://tile.openstreetmap.org/{z}/{x}/{y}.png'),
                                            if (tempLocation != null)
                                              MarkerLayer(markers: [
                                                Marker(
                                                    point: tempLocation!,
                                                    width: 40,
                                                    height: 40,
                                                    child: const Icon(
                                                        Icons.location_on,
                                                        color: Colors.red,
                                                        size: 30))
                                              ]),
                                          ],
                                        );
                                      },
                                    ),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.all(16),
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.end,
                                      children: [
                                        TextButton(
                                            onPressed: () =>
                                                Navigator.of(ctx).pop(),
                                            child: Text('Cancel',
                                                style: TextStyle(
                                                    color: context.palette
                                                        .textSecondary))),
                                        const SizedBox(width: 8),
                                        ElevatedButton(
                                            onPressed: () => Navigator.of(ctx)
                                                .pop(tempLocation),
                                            child: const Text('Confirm')),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        );
                        if (result != null) {
                          setDialogState(() => editLocation = result);
                        }
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: context.palette.pageBg,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                              color: editLocation != null
                                  ? AppColors.accentTeal
                                  : context.palette.textFaint),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.map_rounded,
                                color: editLocation != null
                                    ? AppColors.accentTeal
                                    : context.palette.textSecondary),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                editLocation != null
                                    ? 'Location: ${editLocation!.latitude.toStringAsFixed(4)}, ${editLocation!.longitude.toStringAsFixed(4)}'
                                    : 'Select Location on Map',
                                style: TextStyle(
                                    color: editLocation != null
                                        ? context.palette.textPrimary
                                        : context.palette.textSecondary),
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
                          onPressed: () => Navigator.of(ctx).pop(false),
                          child: Text('Cancel',
                              style: TextStyle(
                                  color: context.palette.textSecondary)),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton(
                          onPressed: () {
                            if (editFormKey.currentState!.validate()) {
                              Navigator.of(ctx).pop(true);
                            }
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.accent,
                          ),
                          child: const Text('Save'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      }),
    );

    if (confirmed != true) {
      editTitleCtrl.dispose();
      editMsgCtrl.dispose();
      editCityCtrl.dispose();
      return;
    }

    try {
      final ok = await _apiService.updateAlert(
        alert.alertId,
        title: editTitleCtrl.text.trim(),
        message: editMsgCtrl.text.trim(),
        city: editCityCtrl.text.trim(),
        lat: editLocation?.latitude,
        lon: editLocation?.longitude,
      );
      if (!ok) throw ApiException('Update rejected', 403);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Alert updated successfully'),
            backgroundColor: Color(0xFF66BB6A),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error updating alert: $e'),
            backgroundColor: const Color(0xFFEF5350),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      editTitleCtrl.dispose();
      editMsgCtrl.dispose();
      editCityCtrl.dispose();
    }
  }

  Future<void> _deleteAlert(AlertBroadcast alert) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.palette.panel,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: Text('Delete Alert',
            style: TextStyle(color: context.palette.textPrimary)),
        content: Text(
          'Are you sure you want to delete the alert "${alert.title}"? This action cannot be undone.',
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
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFEF5350),
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    try {
      final ok = await _apiService.deleteAlert(alert.alertId);
      if (!ok) throw ApiException('Delete rejected', 403);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Alert deleted successfully'),
            backgroundColor: Color(0xFF66BB6A),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error deleting alert: $e'),
            backgroundColor: const Color(0xFFEF5350),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  String _formatDateTime(DateTime dt) {
    return '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year} '
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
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

  @override
  Widget build(BuildContext context) {
    final userRole = Provider.of<AuthProvider>(context).role;
    final currentUid = FirebaseAuth.instance.currentUser?.uid ?? '';
    final isAdmin = userRole == 'admin';
    final canBroadcast = isAdmin || userRole == 'publicService';
    final isMobile = MediaQuery.sizeOf(context).width < 600;
    final padding = isMobile ? 16.0 : 24.0;

    return SingleChildScrollView(
      padding: EdgeInsets.all(padding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Alert Broadcast',
            style: TextStyle(
              fontSize: isMobile ? 20 : 24,
              fontWeight: FontWeight.bold,
              color: context.palette.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Send alerts to users and view broadcast history',
            style: TextStyle(
              fontSize: isMobile ? 12 : 14,
              color: context.palette.textSecondary,
            ),
          ),
          const SizedBox(height: 20),

          // Broadcast form -- only for admin / publicService
          if (canBroadcast) ...[
            Container(
              width: double.infinity,
              padding: EdgeInsets.all(isMobile ? 16.0 : 24.0),
              decoration: BoxDecoration(
                color: context.palette.panel,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'New Broadcast',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: context.palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _titleController,
                      style: TextStyle(color: context.palette.textPrimary),
                      decoration: _inputDecoration(
                        context: context,
                        label: 'Title',
                        hint: 'e.g., Severe Weather Warning',
                        icon: Icons.title_rounded,
                      ),
                      validator: (value) {
                        if (value == null || value.trim().isEmpty) {
                          return 'Title is required';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _messageController,
                      style: TextStyle(color: context.palette.textPrimary),
                      maxLines: 2,
                      decoration: _inputDecoration(
                        context: context,
                        label: 'Message',
                        hint: 'Alert message...',
                        icon: Icons.message_rounded,
                        alignLabelWithHint: true,
                      ),
                      validator: (value) {
                        if (value == null || value.trim().isEmpty) {
                          return 'Message is required';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _cityController,
                      style: TextStyle(color: context.palette.textPrimary),
                      decoration: _inputDecoration(
                        context: context,
                        label: 'Target City',
                        hint: 'e.g., Pune',
                        icon: Icons.location_city_rounded,
                      ),
                      validator: (value) {
                        if (value == null || value.trim().isEmpty) {
                          return 'City is required';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 12),
                    // Map Location Picker Button
                    InkWell(
                      onTap: _pickLocationOnMap,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 14),
                        decoration: BoxDecoration(
                          color: context.palette.pageBg,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: _selectedLocation != null
                                ? AppColors.accentTeal
                                : context.palette.textFaint,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.map_rounded,
                              color: _selectedLocation != null
                                  ? AppColors.accentTeal
                                  : context.palette.textSecondary,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                _selectedLocation != null
                                    ? 'Location: ${_selectedLocation!.latitude.toStringAsFixed(4)}, ${_selectedLocation!.longitude.toStringAsFixed(4)}'
                                    : 'Select Location on Map',
                                style: TextStyle(
                                  color: _selectedLocation != null
                                      ? context.palette.textPrimary
                                      : context.palette.textSecondary,
                                ),
                              ),
                            ),
                            if (_selectedLocation != null)
                              const Icon(Icons.check_circle_rounded,
                                  color: Colors.green, size: 18),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: _isSending ? null : _sendBroadcast,
                        icon: _isSending
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.send, size: 18),
                        label:
                            Text(_isSending ? 'Sending...' : 'Send Broadcast'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFFFA726),
                          foregroundColor: Colors.white,
                          disabledBackgroundColor:
                              const Color(0xFFFFA726).withValues(alpha: 0.5),
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 24),
          ],

          // Broadcast history
          Text(
            'Broadcast History',
            style: TextStyle(
              fontSize: isMobile ? 16 : 18,
              fontWeight: FontWeight.bold,
              color: context.palette.textPrimary,
            ),
          ),
          const SizedBox(height: 12),

          StreamBuilder<List<AlertBroadcast>>(
            stream: pollStream(
              const Duration(seconds: 10),
              () => _apiService
                  .getAlerts()
                  .then((list) => list.map(AlertBroadcast.fromJson).toList()),
            ),
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const SkeletonAlertList(count: 4);
              }

              if (snapshot.hasError) {
                return Center(
                  child: Text(
                    'Error loading alerts:\n${snapshot.error}',
                    style: const TextStyle(color: Colors.redAccent),
                    textAlign: TextAlign.center,
                  ),
                );
              }

              final alerts = (snapshot.data ?? <AlertBroadcast>[])
                  .toList()
                ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

              if (alerts.isEmpty) {
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.campaign_rounded,
                          size: 64, color: context.palette.textFaint),
                      const SizedBox(height: 16),
                      Text(
                        'No alerts broadcast yet',
                        style: TextStyle(
                          fontSize: 16,
                          color: context.palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                );
              }

              return ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: alerts.length,
                separatorBuilder: (context, index) =>
                    const SizedBox(height: 12),
                itemBuilder: (context, index) {
                  final alert = alerts[index];
                  final isOwner = alert.createdBy == currentUid;
                  final canModify = isOwner || isAdmin;

                  return Container(
                    padding: EdgeInsets.all(isMobile ? 14.0 : 18.0),
                    decoration: BoxDecoration(
                      color: context.palette.panel,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: context.palette.border,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Title row with action buttons
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFA726)
                                    .withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Icon(
                                Icons.campaign_rounded,
                                color: Color(0xFFFFA726),
                                size: 20,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    alert.title,
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                      color: context.palette.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    _formatDateTime(alert.createdAt),
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: context.palette.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (canModify) ...[
                              IconButton(
                                onPressed: () => _editAlert(alert),
                                icon: const Icon(Icons.edit_rounded, size: 18),
                                color: AppColors.accentTeal,
                                tooltip: 'Edit',
                                constraints: const BoxConstraints(),
                                padding: const EdgeInsets.all(6),
                              ),
                              const SizedBox(width: 4),
                              IconButton(
                                onPressed: () => _deleteAlert(alert),
                                icon:
                                    const Icon(Icons.delete_rounded, size: 18),
                                color: const Color(0xFFEF5350),
                                tooltip: 'Delete',
                                constraints: const BoxConstraints(),
                                padding: const EdgeInsets.all(6),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 10),

                        // Message
                        Text(
                          alert.message,
                          style: TextStyle(
                            fontSize: 13,
                            color: context.palette.textPrimary,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 10),

                        // City, Creator chips and View on Map
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            _infoChip(
                              context: context,
                              icon: Icons.location_city_rounded,
                              label: alert.targetCity,
                            ),
                            _infoChip(
                              context: context,
                              icon: Icons.person_rounded,
                              label: alert.createdByName.isNotEmpty
                                  ? alert.createdByName
                                  : 'Unknown',
                            ),
                            if (alert.lat != null && alert.lon != null)
                              InkWell(
                                onTap: () {
                                  // This would ideally navigate to the map screen and center on the location
                                  // For now, we show a small map dialog
                                  _showLocationDialog(alert);
                                },
                                borderRadius: BorderRadius.circular(6),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: AppColors.accentTeal
                                        .withValues(alpha: 0.15),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(
                                        color: AppColors.accentTeal
                                            .withValues(alpha: 0.3)),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.map_rounded,
                                          size: 14, color: AppColors.accentTeal),
                                      SizedBox(width: 6),
                                      Text(
                                        'View on Map',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: AppColors.accentTeal,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ],
      ),
    );
  }

  void _showLocationDialog(AlertBroadcast alert) {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: context.palette.panel,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  const Icon(Icons.campaign_rounded, color: Color(0xFFFFA726)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(alert.title,
                            style: TextStyle(
                                color: context.palette.textPrimary,
                                fontWeight: FontWeight.bold)),
                        Text(alert.targetCity,
                            style: TextStyle(
                                color: context.palette.textSecondary,
                                fontSize: 12)),
                      ],
                    ),
                  ),
                  IconButton(
                      icon: Icon(Icons.close,
                          color: context.palette.textSecondary),
                      onPressed: () => Navigator.of(ctx).pop()),
                ],
              ),
            ),
            SizedBox(
              height: 300,
              width: 400,
              child: FlutterMap(
                options: MapOptions(
                  initialCenter: LatLng(alert.lat!, alert.lon!),
                  initialZoom: 14,
                ),
                children: [
                  TileLayer(
                      urlTemplate:
                          'https://tile.openstreetmap.org/{z}/{x}/{y}.png'),
                  MarkerLayer(
                    markers: [
                      Marker(
                        point: LatLng(alert.lat!, alert.lon!),
                        width: 40,
                        height: 40,
                        child: const Icon(Icons.location_on,
                            color: Colors.red, size: 30),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }

  Widget _infoChip(
      {required IconData icon,
      required String label,
      required BuildContext context}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: context.palette.panelAlt,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: context.palette.textSecondary),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              color: context.palette.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
