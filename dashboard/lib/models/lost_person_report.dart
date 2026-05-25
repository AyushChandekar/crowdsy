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
    final data = doc.data() as Map<String, dynamic>;
    return LostPersonReport(
      reportId: doc.id,
      reporterUserId: data['reporterUserId'] ?? '',
      reporterName: data['reporterName'] ?? '',
      name: data['name'] ?? '',
      description: data['description'] ?? '',
      imageUrl: data['imageUrl'] ?? '',
      lat: (data['lat'] as num?)?.toDouble() ?? 0.0,
      lon: (data['lon'] as num?)?.toDouble() ?? 0.0,
      city: data['city'] ?? '',
      status: data['status'] ?? 'PENDING',
      approvedAt: (data['approvedAt'] as Timestamp?)?.toDate(),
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
