import 'package:cloud_firestore/cloud_firestore.dart';

class CrowdTile {
  final String tileId;
  final double lat;
  final double lon;
  final int userCount;
  final int opencvCount;
  final String densityLevel;
  final double densityValue;
  final DateTime updatedAt;

  CrowdTile({
    required this.tileId,
    required this.lat,
    required this.lon,
    required this.userCount,
    required this.opencvCount,
    required this.densityLevel,
    required this.densityValue,
    required this.updatedAt,
  });

  factory CrowdTile.fromFirestore(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>;
    return CrowdTile(
      tileId: doc.id,
      lat: (data['lat'] as num?)?.toDouble() ?? 0.0,
      lon: (data['lon'] as num?)?.toDouble() ?? 0.0,
      userCount: (data['userCount'] as num?)?.toInt() ?? 0,
      opencvCount: (data['opencvCount'] as num?)?.toInt() ?? 0,
      densityLevel: data['densityLevel'] ?? 'LOW',
      densityValue: (data['densityValue'] as num?)?.toDouble() ?? 0.0,
      updatedAt: _parseDate(data['updatedAt']),
    );
  }

  factory CrowdTile.fromJson(Map<String, dynamic> json) {
    return CrowdTile(
      tileId: json['tileId'] ?? json['id'] ?? '',
      lat: (json['lat'] as num?)?.toDouble() ?? 0.0,
      lon: (json['lon'] as num?)?.toDouble() ?? 0.0,
      userCount: (json['userCount'] as num?)?.toInt() ?? 0,
      opencvCount: (json['opencvCount'] as num?)?.toInt() ?? 0,
      densityLevel: json['densityLevel'] ?? 'LOW',
      densityValue: (json['densityValue'] as num?)?.toDouble() ?? 0.0,
      updatedAt: _parseDate(json['updatedAt']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'tileId': tileId,
      'lat': lat,
      'lon': lon,
      'userCount': userCount,
      'opencvCount': opencvCount,
      'densityLevel': densityLevel,
      'densityValue': densityValue,
      'updatedAt': updatedAt.toIso8601String(),
    };
  }

  static DateTime _parseDate(Object? value) {
    if (value is Timestamp) {
      return value.toDate();
    }
    if (value is DateTime) {
      return value;
    }
    if (value is String) {
      return DateTime.tryParse(value) ?? DateTime.now();
    }
    return DateTime.now();
  }
}
