import 'package:cloud_firestore/cloud_firestore.dart';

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
  final DateTime createdAt;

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
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime(2000);

  factory LostPersonReport.fromFirestore(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>? ?? {};
    
    DateTime? createdAt;
    try {
      final ts = data['createdAt'];
      if (ts is Timestamp) {
        createdAt = ts.toDate();
      } else if (ts is String) {
        createdAt = DateTime.tryParse(ts);
      }
    } catch (_) {}

    DateTime? approvedAt;
    try {
      final ts = data['approvedAt'];
      if (ts is Timestamp) {
        approvedAt = ts.toDate();
      } else if (ts is String) {
        approvedAt = DateTime.tryParse(ts);
      }
    } catch (_) {}

    return LostPersonReport(
      reportId: doc.id,
      reporterUserId: data['reporterUserId']?.toString() ?? '',
      reporterName: data['reporterName']?.toString() ?? '',
      name: data['name']?.toString() ?? '',
      description: data['description']?.toString() ?? '',
      imageUrl: data['imageUrl']?.toString() ?? '',
      lat: (data['lat'] as num?)?.toDouble() ?? 0.0,
      lon: (data['lon'] as num?)?.toDouble() ?? 0.0,
      city: data['city']?.toString() ?? '',
      status: data['status']?.toString() ?? 'PENDING',
      approvedAt: approvedAt,
      createdAt: createdAt,
    );
  }

  factory LostPersonReport.fromJson(Map<String, dynamic> json) {
    return LostPersonReport(
      reportId: json['reportId'] ?? json['id'] ?? '',
      reporterUserId: json['reporterUserId'] ?? '',
      reporterName: json['reporterName'] ?? '',
      name: json['name'] ?? '',
      description: json['description'] ?? '',
      imageUrl: json['imageUrl'] ?? '',
      lat: (json['lat'] as num?)?.toDouble() ?? 0.0,
      lon: (json['lon'] as num?)?.toDouble() ?? 0.0,
      city: json['city'] ?? '',
      status: json['status'] ?? 'PENDING',
      approvedAt: json['approvedAt'] != null
          ? DateTime.tryParse(json['approvedAt'].toString())
          : null,
      createdAt: json['createdAt'] != null
          ? DateTime.tryParse(json['createdAt'].toString())
          : null,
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
