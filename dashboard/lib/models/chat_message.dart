import 'package:cloud_firestore/cloud_firestore.dart';

import '../utils/firestore_utils.dart';

class ChatMessage {
  final String id;
  final String senderId;
  final String senderName;
  final String senderRole; // citizen, publicService, admin
  final String text;
  final String type; // text, location, predefined, call_request
  final double? lat;
  final double? lon;
  final DateTime createdAt;

  ChatMessage({
    required this.id,
    required this.senderId,
    required this.senderName,
    required this.senderRole,
    required this.text,
    required this.type,
    this.lat,
    this.lon,
    required this.createdAt,
  });

  factory ChatMessage.fromFirestore(DocumentSnapshot doc) {
    final data = (doc.data() as Map<String, dynamic>?) ?? <String, dynamic>{};
    return ChatMessage(
      id: doc.id,
      senderId: (data['senderId'] ?? '').toString(),
      senderName: (data['senderName'] ?? '').toString(),
      senderRole: (data['senderRole'] ?? '').toString(),
      text: (data['text'] ?? '').toString(),
      type: (data['type'] ?? 'text').toString(),
      lat: (data['lat'] as num?)?.toDouble(),
      lon: (data['lon'] as num?)?.toDouble(),
      createdAt: parseDateTimeOrNow(data['createdAt']),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'senderId': senderId,
      'senderName': senderName,
      'senderRole': senderRole,
      'text': text,
      'type': type,
      if (lat != null) 'lat': lat,
      if (lon != null) 'lon': lon,
      'createdAt': FieldValue.serverTimestamp(),
    };
  }
}

/// Firestore structure:
/// chats/{chatId}
///   - participants: [userId, responderId]
///   - participantNames: {userId: "name", responderId: "name"}
///   - createdAt: Timestamp
///   - lastMessage: String
///   - lastMessageAt: Timestamp
///   - status: "active" | "closed"
///   - callerLocationShared: bool
///
/// chats/{chatId}/messages/{messageId}
///   - (ChatMessage fields)
