import 'package:cloud_firestore/cloud_firestore.dart';

import '../utils/firestore_utils.dart';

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
    final data = (doc.data() as Map<String, dynamic>?) ?? <String, dynamic>{};
    return CrowdTile(
      tileId: doc.id,
      lat: (data['lat'] as num?)?.toDouble() ?? 0.0,
      lon: (data['lon'] as num?)?.toDouble() ?? 0.0,
      userCount: (data['userCount'] as num?)?.toInt() ?? 0,
      opencvCount: (data['opencvCount'] as num?)?.toInt() ?? 0,
      densityLevel: (data['densityLevel'] as String?)?.trim().isNotEmpty == true
          ? (data['densityLevel'] as String).trim()
          : 'LOW',
      densityValue: (data['densityValue'] as num?)?.toDouble() ?? 0.0,
      updatedAt: parseDateTimeOrNow(data['updatedAt']),
    );
  }

  factory CrowdTile.fromJson(Map<String, dynamic> json) {
    return CrowdTile(
      tileId: json['tileId'] ?? json['id'] ?? '',
      lat: (json['lat'] as num?)?.toDouble() ?? 0.0,
      lon: (json['lon'] as num?)?.toDouble() ?? 0.0,
      userCount: (json['userCount'] as num?)?.toInt() ?? 0,
      opencvCount: (json['opencvCount'] as num?)?.toInt() ?? 0,
      densityLevel: (json['densityLevel'] as String?)?.trim().isNotEmpty == true
          ? (json['densityLevel'] as String).trim()
          : 'LOW',
      densityValue: (json['densityValue'] as num?)?.toDouble() ?? 0.0,
      updatedAt: parseDateTimeOrNow(json['updatedAt']),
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
}
