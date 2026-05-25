import 'package:cloud_firestore/cloud_firestore.dart';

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
    final data = doc.data() as Map<String, dynamic>;
    return AlertBroadcast(
      alertId: doc.id,
      title: data['title'] ?? '',
      message: data['message'] ?? '',
      targetCity: data['targetCity'] ?? '',
      targetZone: data['targetZone'] ?? '',
      createdAt: (data['createdAt'] as Timestamp?)?.toDate() ?? DateTime.now(),
      createdBy: data['createdBy'] ?? '',
      createdByName: data['createdByName'] ?? '',
    );
  }

  factory AlertBroadcast.fromJson(Map<String, dynamic> json) {
    return AlertBroadcast(
      alertId: json['alertId'] ?? json['id'] ?? '',
      title: json['title'] ?? '',
      message: json['message'] ?? '',
      targetCity: json['targetCity'] ?? '',
      targetZone: json['targetZone'] ?? '',
      createdAt: json['createdAt'] != null
          ? DateTime.tryParse(json['createdAt'].toString()) ?? DateTime.now()
          : DateTime.now(),
      createdBy: json['createdBy'] ?? '',
      createdByName: json['createdByName'] ?? '',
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
