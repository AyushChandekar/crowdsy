import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets/skeleton.dart';

class UserManagementScreen extends StatefulWidget {
  const UserManagementScreen({super.key});

  @override
  State<UserManagementScreen> createState() => _UserManagementScreenState();
}

class _UserManagementScreenState extends State<UserManagementScreen> {
  bool _isProcessing = false;

  Future<void> _updateVerificationStatus(String userId, String status) async {
    setState(() => _isProcessing = true);
    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(userId)
          .update({'verificationStatus': status});
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(status == 'APPROVED'
                ? 'User approved successfully'
                : 'User rejected'),
            backgroundColor: status == 'APPROVED'
                ? const Color(0xFF66BB6A)
                : const Color(0xFFFFA726),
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

  String _formatDateTime(DateTime dt) {
    return '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year} '
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isMobile = screenWidth < 600;
    final padding = isMobile ? 16.0 : 24.0;

    return DefaultTabController(
      length: 2,
      child: Padding(
        padding: EdgeInsets.all(padding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'User Management',
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.bold,
                color: context.palette.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Verify and manage public service personnel',
              style: TextStyle(
                fontSize: 14,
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
                    icon: Icon(Icons.hourglass_empty_rounded, size: 18),
                    text: 'Pending Verification',
                  ),
                  Tab(
                    icon: Icon(Icons.verified_user_rounded, size: 18),
                    text: 'Verified Users',
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Expanded(
              child: TabBarView(
                children: [
                  _buildPendingTab(isMobile),
                  _buildVerifiedTab(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPendingTab(bool isMobile) {
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('users')
          .where('role', isEqualTo: 'publicService')
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const SkeletonUserList(count: 4);
        }

        if (snapshot.hasError) {
          return Center(
            child: Text(
              'Error loading users:\n${snapshot.error}',
              style: const TextStyle(color: Colors.redAccent),
              textAlign: TextAlign.center,
            ),
          );
        }

        final docs = (snapshot.data?.docs ?? [])
            .where((d) =>
                (d.data() as Map<String, dynamic>?)?['verificationStatus'] ==
                'PENDING')
            .toList();

        if (docs.isEmpty) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.hourglass_empty_rounded,
                    size: 64, color: context.palette.textFaint),
                const SizedBox(height: 16),
                Text(
                  'No pending verifications',
                  style: TextStyle(
                    fontSize: 16,
                    color: context.palette.textSecondary,
                  ),
                ),
              ],
            ),
          );
        }

        final users = docs.map((d) {
          final data = d.data() as Map<String, dynamic>;
          return {'id': d.id, ...data};
        }).toList();

        // Sort client-side by createdAt descending
        users.sort((a, b) {
          final aTime = (a['createdAt'] as Timestamp?)?.toDate() ?? DateTime(2000);
          final bTime = (b['createdAt'] as Timestamp?)?.toDate() ?? DateTime(2000);
          return bTime.compareTo(aTime);
        });

        return ListView.builder(
          itemCount: users.length,
          itemBuilder: (context, index) {
            final user = users[index];
            final createdAt = (user['createdAt'] as Timestamp?)?.toDate();

            return Card(
              color: context.palette.panel,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              margin: const EdgeInsets.only(bottom: 12),
              child: Padding(
                padding: EdgeInsets.all(isMobile ? 14 : 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        CircleAvatar(
                          backgroundColor:
                              AppColors.accentTeal.withValues(alpha: 0.15),
                          child: const Icon(Icons.person_rounded,
                              color: AppColors.accentTeal),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                user['name'] ?? 'Unknown',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                  color: context.palette.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                user['email'] ?? '',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: context.palette.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.orange.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: const Text(
                            'PENDING',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: Colors.orange,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 16,
                      runSpacing: 8,
                      children: [
                        _infoChip(Icons.location_city_rounded,
                            user['city'] ?? 'N/A'),
                        _infoChip(_serviceIcon(user['serviceType'] as String?),
                            user['serviceType'] ?? 'N/A'),
                        if (createdAt != null)
                          _infoChip(Icons.calendar_today_rounded,
                              _formatDateTime(createdAt)),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        ElevatedButton.icon(
                          onPressed: _isProcessing
                              ? null
                              : () => _updateVerificationStatus(
                                  user['id'], 'REJECTED'),
                          icon: const Icon(Icons.close_rounded, size: 16),
                          label: const Text('Reject'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFFEF5350),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 20, vertical: 10),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        ElevatedButton.icon(
                          onPressed: _isProcessing
                              ? null
                              : () => _updateVerificationStatus(
                                  user['id'], 'APPROVED'),
                          icon: const Icon(Icons.check_rounded, size: 16),
                          label: const Text('Approve'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF66BB6A),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 20, vertical: 10),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildVerifiedTab() {
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('users')
          .where('role', isEqualTo: 'publicService')
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const SkeletonDataTable(rows: 5);
        }

        if (snapshot.hasError) {
          return Center(
            child: Text(
              'Error loading users:\n${snapshot.error}',
              style: const TextStyle(color: Colors.redAccent),
              textAlign: TextAlign.center,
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
                Icon(Icons.verified_user_outlined,
                    size: 64, color: context.palette.textFaint),
                const SizedBox(height: 16),
                Text(
                  'No verified users yet',
                  style: TextStyle(
                    fontSize: 16,
                    color: context.palette.textSecondary,
                  ),
                ),
              ],
            ),
          );
        }

        final users = docs.map((d) {
          final data = d.data() as Map<String, dynamic>;
          return {'id': d.id, ...data};
        }).toList();

        // Sort client-side by name
        users.sort((a, b) =>
            (a['name'] ?? '').toString().compareTo((b['name'] ?? '').toString()));

        return Container(
          decoration: BoxDecoration(
            color: context.palette.panel,
            borderRadius: BorderRadius.circular(12),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SingleChildScrollView(
              child: DataTable(
                headingRowColor: WidgetStateProperty.all(
                  context.palette.panelAlt,
                ),
                dataRowColor: WidgetStateProperty.resolveWith(
                  (states) {
                    if (states.contains(WidgetState.hovered)) {
                      return context.palette.panelAlt;
                    }
                    return Colors.transparent;
                  },
                ),
                columnSpacing: 32,
                columns: [
                  DataColumn(
                    label: Text('NAME',
                        style: TextStyle(
                            color: context.palette.textSecondary,
                            fontWeight: FontWeight.w600)),
                  ),
                  DataColumn(
                    label: Text('EMAIL',
                        style: TextStyle(
                            color: context.palette.textSecondary,
                            fontWeight: FontWeight.w600)),
                  ),
                  DataColumn(
                    label: Text('SERVICE TYPE',
                        style: TextStyle(
                            color: context.palette.textSecondary,
                            fontWeight: FontWeight.w600)),
                  ),
                  DataColumn(
                    label: Text('CITY',
                        style: TextStyle(
                            color: context.palette.textSecondary,
                            fontWeight: FontWeight.w600)),
                  ),
                ],
                rows: users.map((user) {
                  return DataRow(cells: [
                    DataCell(
                      Text(
                        user['name'] ?? 'Unknown',
                        style: TextStyle(
                          color: context.palette.textPrimary,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    DataCell(
                      Text(
                        user['email'] ?? '',
                        style: TextStyle(
                            color: context.palette.textSecondary, fontSize: 13),
                      ),
                    ),
                    DataCell(
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: AppColors.accentTeal.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          user['serviceType'] ?? 'N/A',
                          style: const TextStyle(
                            color: AppColors.accentTeal,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                    DataCell(
                      Text(
                        user['city'] ?? '',
                        style: TextStyle(
                            color: context.palette.textSecondary, fontSize: 13),
                      ),
                    ),
                  ]);
                }).toList(),
              ),
            ),
          ),
        );
      },
    );
  }

  /// Icon matching a public-service type — the police badge must not be reused
  /// for Fire or Ambulance personnel.
  IconData _serviceIcon(String? serviceType) {
    switch (serviceType) {
      case 'Fire':
        return Icons.local_fire_department_rounded;
      case 'Police':
        return Icons.local_police_rounded;
      case 'Ambulance':
        return Icons.medical_services_rounded;
      default:
        return Icons.badge_rounded;
    }
  }

  Widget _infoChip(IconData icon, String text) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: context.palette.textSecondary),
        const SizedBox(width: 4),
        Text(
          text,
          style: TextStyle(
            fontSize: 13,
            color: context.palette.textPrimary,
          ),
        ),
      ],
    );
  }
}
