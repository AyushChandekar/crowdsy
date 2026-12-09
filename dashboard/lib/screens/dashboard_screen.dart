import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../widgets/stat_card.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  // Keep streams as fields so they survive rebuilds
  late final Stream<QuerySnapshot> _sosStream;
  late final Stream<QuerySnapshot> _usersStream;
  late final Stream<QuerySnapshot> _lostStream;
  late final Stream<QuerySnapshot> _tilesStream;

  @override
  void initState() {
    super.initState();
    _sosStream = FirebaseFirestore.instance
        .collection('sos_requests')
        .where('status', isNotEqualTo: 'RESOLVED')
        .snapshots();
    _usersStream =
        FirebaseFirestore.instance.collection('users').snapshots();
    _lostStream = FirebaseFirestore.instance
        .collection('lost_person_reports')
        .where('status', isEqualTo: 'PENDING')
        .snapshots();
    _tilesStream =
        FirebaseFirestore.instance.collection('crowd_tiles').snapshots();
  }

  @override
  Widget build(BuildContext context) {
    final isMobile = MediaQuery.sizeOf(context).width < 600;
    final padding = isMobile ? 16.0 : 24.0;

    return Scaffold(
      backgroundColor: const Color(0xFF0F1923),
      body: SingleChildScrollView(
        padding: EdgeInsets.all(padding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Dashboard Overview',
              style: TextStyle(
                fontSize: isMobile ? 20 : 24,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Real-time metrics across the Crowdsy platform',
              style: TextStyle(
                fontSize: isMobile ? 12 : 14,
                color: Colors.grey.shade400,
              ),
            ),
            const SizedBox(height: 20),

            // Stat cards
            LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxWidth < 500) {
                  return GridView.count(
                    crossAxisCount: 2,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: 1.3,
                    children: _buildCards(short: true),
                  );
                }
                return Wrap(
                  spacing: 16,
                  runSpacing: 16,
                  children: _buildCards(short: false)
                      .map((c) => SizedBox(width: 260, child: c))
                      .toList(),
                );
              },
            ),
            const SizedBox(height: 24),

            _buildCrowdDensitySummary(isMobile),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildCards({required bool short}) {
    return [
      _statCard(
        stream: _sosStream,
        title: short ? 'Active SOS' : 'Active SOS',
        icon: Icons.emergency,
        color: Colors.red,
      ),
      _statCard(
        stream: _usersStream,
        title: short ? 'Users' : 'Total Users',
        icon: Icons.people,
        color: Colors.blue,
      ),
      _statCard(
        stream: _lostStream,
        title: short ? 'Pending Lost' : 'Pending Lost Persons',
        icon: Icons.person_search,
        color: Colors.orange,
      ),
      _statCard(
        stream: _tilesStream,
        title: short ? 'Zones' : 'Monitored Zones',
        icon: Icons.grid_view_rounded,
        color: Colors.green,
      ),
    ];
  }

  Widget _statCard({
    required Stream<QuerySnapshot> stream,
    required String title,
    required IconData icon,
    required Color color,
  }) {
    return StreamBuilder<QuerySnapshot>(
      stream: stream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return StatCard(title: title, value: '–', icon: icon, color: color);
        }
        final isLoading =
            snapshot.connectionState == ConnectionState.waiting &&
                !snapshot.hasData;
        final count = snapshot.hasData ? snapshot.data!.docs.length : 0;
        return StatCard(
          title: title,
          value: isLoading ? '...' : count.toString(),
          icon: icon,
          color: color,
        );
      },
    );
  }

  Widget _buildCrowdDensitySummary(bool isMobile) {
    return StreamBuilder<QuerySnapshot>(
      stream: _tilesStream,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: CircularProgressIndicator(),
            ),
          );
        }

        if (snapshot.hasError ||
            !snapshot.hasData ||
            snapshot.data!.docs.isEmpty) {
          return Container(
            width: double.infinity,
            padding: EdgeInsets.all(isMobile ? 16.0 : 24.0),
            decoration: BoxDecoration(
              color: const Color(0xFF1A2632),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              'No crowd density data available.',
              style: TextStyle(color: Colors.grey.shade400, fontSize: 14),
            ),
          );
        }

        final docs = snapshot.data!.docs;
        int greenCount = 0;
        int yellowCount = 0;
        int redCount = 0;

        for (final doc in docs) {
          final data = (doc.data() as Map<String, dynamic>?) ?? const <String, dynamic>{};
          final level =
              (data['densityLevel'] as String?)?.toUpperCase() ?? '';
          switch (level) {
            case 'GREEN':
              greenCount++;
            case 'YELLOW':
              yellowCount++;
            case 'RED':
              redCount++;
          }
        }

        return Container(
          width: double.infinity,
          padding: EdgeInsets.all(isMobile ? 16.0 : 24.0),
          decoration: BoxDecoration(
            color: const Color(0xFF1A2632),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Crowd Density Summary',
                style: TextStyle(
                  fontSize: isMobile ? 16 : 18,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                '${docs.length} zones monitored: '
                '$greenCount low, $yellowCount moderate, $redCount high.',
                style: TextStyle(
                  fontSize: isMobile ? 12 : 14,
                  color: Colors.grey.shade300,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  _densityChip('Low', greenCount, Colors.green),
                  _densityChip('Moderate', yellowCount, Colors.yellow),
                  _densityChip('High', redCount, Colors.red),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _densityChip(String label, int count, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '$label: $count',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
