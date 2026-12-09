import 'package:cloud_firestore/cloud_firestore.dart';

class SOSRequest {
  final String sosId;
  final String userId;
  final String emergencyType;
  final double lat;
  final double lon;
  final String city;
  final String status;
  final String smsStatus;
  final String whatsappStatus;
  final DateTime createdAt;

  SOSRequest({
    required this.sosId,
    required this.userId,
    required this.emergencyType,
    required this.lat,
    required this.lon,
    required this.city,
    required this.status,
    required this.smsStatus,
    required this.whatsappStatus,
    required this.createdAt,
  });

  factory SOSRequest.fromFirestore(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>?;
    return SOSRequest(
      sosId: doc.id,
      userId: data?['userId'] ?? '',
      emergencyType: data?['emergencyType'] ?? 'UNKNOWN',
      lat: (data?['lat'] as num?)?.toDouble() ?? 0.0,
      lon: (data?['lon'] as num?)?.toDouble() ?? 0.0,
      city: data?['city'] ?? '',
      status: data?['status'] ?? 'NEW',
      smsStatus: data?['smsStatus'] ?? 'PENDING',
      whatsappStatus: data?['whatsappStatus'] ?? 'PENDING',
      createdAt: (data?['createdAt'] as Timestamp?)?.toDate() ?? DateTime.now(),
    );
  }

  factory SOSRequest.fromJson(Map<String, dynamic> json) {
    return SOSRequest(
      sosId: json['sosId'] ?? json['id'] ?? '',
      userId: json['userId'] ?? '',
      emergencyType: json['emergencyType'] ?? 'UNKNOWN',
      lat: (json['lat'] as num?)?.toDouble() ?? 0.0,
      lon: (json['lon'] as num?)?.toDouble() ?? 0.0,
      city: json['city'] ?? '',
      status: json['status'] ?? 'NEW',
      smsStatus: json['smsStatus'] ?? 'PENDING',
      whatsappStatus: json['whatsappStatus'] ?? 'PENDING',
      createdAt: json['createdAt'] != null
          ? DateTime.tryParse(json['createdAt'].toString()) ?? DateTime.now()
          : DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'sosId': sosId,
      'userId': userId,
      'emergencyType': emergencyType,
      'lat': lat,
      'lon': lon,
      'city': city,
      'status': status,
      'smsStatus': smsStatus,
      'whatsappStatus': whatsappStatus,
      'createdAt': createdAt.toIso8601String(),
    };
  }

  SOSRequest copyWith({String? status, String? smsStatus, String? whatsappStatus}) {
    return SOSRequest(
      sosId: sosId,
      userId: userId,
      emergencyType: emergencyType,
      lat: lat,
      lon: lon,
      city: city,
      status: status ?? this.status,
      smsStatus: smsStatus ?? this.smsStatus,
      whatsappStatus: whatsappStatus ?? this.whatsappStatus,
      createdAt: createdAt,
    );
  }
}
