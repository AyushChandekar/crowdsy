import 'package:flutter/material.dart';

class StatusChip extends StatelessWidget {
  final String status;

  const StatusChip({super.key, required this.status});

  static const Map<String, Color> _statusColors = {
    'NEW': Color(0xFFEF5350),
    'PENDING': Color(0xFFEF5350),
    'ACKNOWLEDGED': Color(0xFFFFA726),
    'RESPONDING': Color(0xFF42A5F5),
    'RESOLVED': Color(0xFF66BB6A),
    'APPROVED': Color(0xFF66BB6A),
    'REJECTED': Color(0xFFBDBDBD),
    'SENT': Color(0xFF42A5F5),
    'DELIVERED': Color(0xFF66BB6A),
    'FAILED': Color(0xFFEF5350),
  };

  static const Map<String, IconData> _statusIcons = {
    'NEW': Icons.fiber_new_rounded,
    'PENDING': Icons.hourglass_empty_rounded,
    'ACKNOWLEDGED': Icons.visibility_rounded,
    'RESPONDING': Icons.directions_run_rounded,
    'RESOLVED': Icons.check_circle_rounded,
    'APPROVED': Icons.thumb_up_rounded,
    'REJECTED': Icons.thumb_down_rounded,
    'SENT': Icons.send_rounded,
    'DELIVERED': Icons.done_all_rounded,
    'FAILED': Icons.error_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final upperStatus = status.toUpperCase();
    final color = _statusColors[upperStatus] ?? Colors.grey;
    final icon = _statusIcons[upperStatus] ?? Icons.info_outline_rounded;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.4), width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 5),
          Text(
            upperStatus,
            style: TextStyle(
              color: color,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.5,
            ),
          ),
        ],
      ),
    );
  }
}
