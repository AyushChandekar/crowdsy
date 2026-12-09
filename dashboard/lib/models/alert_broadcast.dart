import 'package:cloud_firestore/cloud_firestore.dart';

import '../utils/firestore_utils.dart';

class AlertBroadcast {
  final String alertId;
  final String title;
  final String message;
  final String targetCity;
  final String targetZone;
  final DateTime createdAt;
  final String createdBy;
  final String createdByName;

  AlertBroadcast({
    required this.alertId,
    required this.title,
    required this.message,
    required this.targetCity,
    required this.targetZone,
    required this.createdAt,
    required this.createdBy,
    this.createdByName = '',
  });

  factory AlertBroadcast.fromFirestore(DocumentSnapshot doc) {
    final data = (doc.data() as Map<String, dynamic>?) ?? <String, dynamic>{};
    return AlertBroadcast(
      alertId: doc.id,
      title: (data['title'] ?? '').toString(),
      message: (data['message'] ?? '').toString(),
      targetCity: (data['targetCity'] ?? '').toString(),
      targetZone: (data['targetZone'] ?? '').toString(),
      createdAt: parseDateTimeOrNow(data['createdAt']),
      createdBy: (data['createdBy'] ?? '').toString(),
      createdByName: (data['createdByName'] ?? '').toString(),
    );
  }

  factory AlertBroadcast.fromJson(Map<String, dynamic> json) {
    return AlertBroadcast(
      alertId: (json['alertId'] ?? json['id'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      message: (json['message'] ?? '').toString(),
      targetCity: (json['targetCity'] ?? '').toString(),
      targetZone: (json['targetZone'] ?? '').toString(),
      createdAt: parseDateTimeOrNow(json['createdAt']),
      createdBy: (json['createdBy'] ?? '').toString(),
      createdByName: (json['createdByName'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'alertId': alertId,
      'title': title,
      'message': message,
      'targetCity': targetCity,
      'targetZone': targetZone,
      'createdAt': createdAt.toIso8601String(),
      'createdBy': createdBy,
      'createdByName': createdByName,
    };
  }
}
