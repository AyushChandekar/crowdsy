import 'package:cloud_firestore/cloud_firestore.dart';

import '../utils/firestore_utils.dart';

class LostPersonReport {
  final String reportId;
  final String reporterUserId;
  final String reporterName;
  final String name;
  final String description;
  final String imageUrl;
  final double lat;
  final double lon;
  final String city;
  final String status;
  final DateTime? approvedAt;

  LostPersonReport({
    required this.reportId,
    required this.reporterUserId,
    this.reporterName = '',
    required this.name,
    required this.description,
    required this.imageUrl,
    required this.lat,
    required this.lon,
    required this.city,
    required this.status,
    this.approvedAt,
  });

  factory LostPersonReport.fromFirestore(DocumentSnapshot doc) {
    final data = (doc.data() as Map<String, dynamic>?) ?? <String, dynamic>{};
    return LostPersonReport(
      reportId: doc.id,
      reporterUserId: (data['reporterUserId'] ?? '').toString(),
      reporterName: (data['reporterName'] ?? '').toString(),
      name: (data['name'] ?? '').toString(),
      description: (data['description'] ?? '').toString(),
      imageUrl: (data['imageUrl'] ?? '').toString(),
      lat: (data['lat'] as num?)?.toDouble() ?? 0.0,
      lon: (data['lon'] as num?)?.toDouble() ?? 0.0,
      city: (data['city'] ?? '').toString(),
      status: (data['status'] ?? 'PENDING').toString(),
      approvedAt: parseDateTime(data['approvedAt']),
    );
  }

  factory LostPersonReport.fromJson(Map<String, dynamic> json) {
    return LostPersonReport(
      reportId: (json['reportId'] ?? json['id'] ?? '').toString(),
      reporterUserId: (json['reporterUserId'] ?? '').toString(),
      reporterName: (json['reporterName'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      description: (json['description'] ?? '').toString(),
      imageUrl: (json['imageUrl'] ?? '').toString(),
      lat: (json['lat'] as num?)?.toDouble() ?? 0.0,
      lon: (json['lon'] as num?)?.toDouble() ?? 0.0,
      city: (json['city'] ?? '').toString(),
      status: (json['status'] ?? 'PENDING').toString(),
      approvedAt: parseDateTime(json['approvedAt']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'reportId': reportId,
      'reporterUserId': reporterUserId,
      'reporterName': reporterName,
      'name': name,
      'description': description,
      'imageUrl': imageUrl,
      'lat': lat,
      'lon': lon,
      'city': city,
      'status': status,
      'approvedAt': approvedAt?.toIso8601String(),
    };
  }

  LostPersonReport copyWith({String? status, DateTime? approvedAt}) {
    return LostPersonReport(
      reportId: reportId,
      reporterUserId: reporterUserId,
      reporterName: reporterName,
      name: name,
      description: description,
      imageUrl: imageUrl,
      lat: lat,
      lon: lon,
      city: city,
      status: status ?? this.status,
      approvedAt: approvedAt ?? this.approvedAt,
    );
  }
}
