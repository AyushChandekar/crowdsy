import 'package:cloud_firestore/cloud_firestore.dart';

class AlertBroadcast {
  final String alertId;
  final String title;
  final String message;
  final String targetCity;
  final String targetZone;
  final double? lat;
  final double? lon;
  final DateTime createdAt;
  final String createdBy;
  final String createdByName;

  AlertBroadcast({
    required this.alertId,
    required this.title,
    required this.message,
    required this.targetCity,
    required this.targetZone,
    this.lat,
    this.lon,
    required this.createdAt,
    required this.createdBy,
    this.createdByName = '',
  });

  factory AlertBroadcast.fromFirestore(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>?;
    return AlertBroadcast(
      alertId: doc.id,
      title: data?['title'] ?? '',
      message: data?['message'] ?? '',
      targetCity: data?['targetCity'] ?? '',
      targetZone: data?['targetZone'] ?? '',
      lat: (data?['lat'] as num?)?.toDouble(),
      lon: (data?['lon'] as num?)?.toDouble(),
      createdAt: (data?['createdAt'] as Timestamp?)?.toDate() ?? DateTime.now(),
      createdBy: data?['createdBy'] ?? '',
      createdByName: data?['createdByName'] ?? '',
    );
  }

  factory AlertBroadcast.fromJson(Map<String, dynamic> json) {
    return AlertBroadcast(
      alertId: json['alertId'] ?? json['id'] ?? '',
      title: json['title'] ?? '',
      message: json['message'] ?? '',
      targetCity: json['targetCity'] ?? '',
      targetZone: json['targetZone'] ?? '',
      lat: (json['lat'] as num?)?.toDouble(),
      lon: (json['lon'] as num?)?.toDouble(),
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
      'lat': lat,
      'lon': lon,
      'createdAt': createdAt.toIso8601String(),
      'createdBy': createdBy,
      'createdByName': createdByName,
    };
  }
}
