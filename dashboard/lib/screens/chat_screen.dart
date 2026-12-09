import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/chat_message.dart';
import '../providers/auth_provider.dart';

class ChatScreen extends StatefulWidget {
  final String chatId;

  const ChatScreen({super.key, required this.chatId});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _messageController = TextEditingController();
  final _scrollController = ScrollController();

  // Predefined messages for non-responder users
  static const List<String> _predefinedMessages = [
    'I need immediate help!',
    'I am injured',
    'There is a fire here',
    'Someone is in danger',
    'I am lost',
    'I am safe now',
    'Send medical help',
    'Situation is getting worse',
    'How far are you?',
    'Thank you for your help',
  ];

  Map<String, dynamic>? _chatData;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadChatData();
  }

  @override
  void dispose() {
    _messageController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadChatData() async {
    final doc = await FirebaseFirestore.instance
        .collection('chats')
        .doc(widget.chatId)
        .get();
    if (mounted && doc.exists) {
      setState(() {
        _chatData = doc.data();
        _isLoading = false;
      });
    } else if (mounted) {
      setState(() => _isLoading = false);
    }
  }

  bool _isResponder(String uid) {
    final auth = Provider.of<AuthProvider>(context, listen: false);
    return auth.role == 'publicService' || auth.role == 'admin';
  }

  Future<void> _sendMessage(String text, {String type = 'text'}) async {
    final auth = Provider.of<AuthProvider>(context, listen: false);
    if (auth.user == null || text.trim().isEmpty) return;

    final userName = _chatData?['participantNames']?[auth.user!.uid] ??
        auth.user!.email ??
        'User';

    final msg = ChatMessage(
      id: '',
      senderId: auth.user!.uid,
      senderName: userName,
      senderRole: auth.role,
      text: text.trim(),
      type: type,
      createdAt: DateTime.now(),
    );

    await FirebaseFirestore.instance
        .collection('chats')
        .doc(widget.chatId)
        .collection('messages')
        .add(msg.toMap());

    // Update last message
    await FirebaseFirestore.instance
        .collection('chats')
        .doc(widget.chatId)
        .update({
      'lastMessage': text.trim(),
      'lastMessageAt': FieldValue.serverTimestamp(),
    });

    _messageController.clear();
    _scrollToBottom();
  }

  Future<void> _sendLocationMessage() async {
    final auth = Provider.of<AuthProvider>(context, listen: false);
    if (auth.user == null) return;

    try {
      LocationPermission perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Location permission required'),
              backgroundColor: Color(0xFFEF5350),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
        return;
      }

      final pos = await Geolocator.getCurrentPosition();
      final userName = _chatData?['participantNames']?[auth.user!.uid] ??
          auth.user!.email ??
          'User';

      await FirebaseFirestore.instance
          .collection('chats')
          .doc(widget.chatId)
          .collection('messages')
          .add({
        'senderId': auth.user!.uid,
        'senderName': userName,
        'senderRole': auth.role,
        'text': 'My location: ${pos.latitude.toStringAsFixed(6)}, ${pos.longitude.toStringAsFixed(6)}',
        'type': 'location',
        'lat': pos.latitude,
        'lon': pos.longitude,
        'createdAt': FieldValue.serverTimestamp(),
      });

      await FirebaseFirestore.instance
          .collection('chats')
          .doc(widget.chatId)
          .update({
        'lastMessage': 'Shared location',
        'lastMessageAt': FieldValue.serverTimestamp(),
        'callerLocationShared': true,
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error sharing location: $e'),
            backgroundColor: const Color(0xFFEF5350),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  void _scrollToBottom() {
    Future.delayed(const Duration(milliseconds: 300), () {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _openLocationInMap(double lat, double lon) async {
    final uri = Uri.parse(
        'https://www.google.com/maps/search/?api=1&query=$lat,$lon');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = Provider.of<AuthProvider>(context);
    final isMobile = MediaQuery.sizeOf(context).width < 600;
    final isResponder = _isResponder(auth.user?.uid ?? '');

    if (_isLoading) {
      return const Scaffold(
        backgroundColor: Color(0xFF0F1923),
        body: Center(child: CircularProgressIndicator()),
      );
    }

    if (_chatData == null) {
      return Scaffold(
        backgroundColor: const Color(0xFF0F1923),
        appBar: AppBar(title: const Text('Chat')),
        body: const Center(
          child: Text('Chat not found', style: TextStyle(color: Colors.white70)),
        ),
      );
    }

    // Get the other participant's name
    final participants = _chatData!['participants'] as List<dynamic>? ?? [];
    final names =
        _chatData!['participantNames'] as Map<String, dynamic>? ?? {};
    final otherUid = participants.firstWhere(
      (p) => p != auth.user?.uid,
      orElse: () => '',
    );
    final otherName = names[otherUid] ?? 'Responder';

    return Scaffold(
      backgroundColor: const Color(0xFF0F1923),
      appBar: AppBar(
        backgroundColor: const Color(0xFF1A2632),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Row(
          children: [
            CircleAvatar(
              radius: 16,
              backgroundColor: Colors.blueAccent.withValues(alpha: 0.2),
              child: Text(
                otherName.isNotEmpty ? otherName[0].toUpperCase() : '?',
                style: const TextStyle(
                  color: Colors.blueAccent,
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                otherName,
                style: const TextStyle(fontSize: 16),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.location_on_outlined),
            tooltip: 'Share my location',
            onPressed: _sendLocationMessage,
          ),
        ],
      ),
      body: Column(
        children: [
          // Messages list
          Expanded(
            child: StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance
                  .collection('chats')
                  .doc(widget.chatId)
                  .collection('messages')
                  .orderBy('createdAt')
                  .snapshots(),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting &&
                    !snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }

                final docs = snapshot.data?.docs ?? [];
                if (docs.isEmpty) {
                  return Center(
                    child: Text(
                      'No messages yet.\nStart the conversation!',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.grey.shade500),
                    ),
                  );
                }

                final messages = docs
                    .map((d) {
                      try {
                        return ChatMessage.fromFirestore(d);
                      } catch (_) {
                        return null;
                      }
                    })
                    .whereType<ChatMessage>()
                    .toList();

                WidgetsBinding.instance
                    .addPostFrameCallback((_) => _scrollToBottom());

                return ListView.builder(
                  controller: _scrollController,
                  padding: EdgeInsets.symmetric(
                    horizontal: isMobile ? 12 : 20,
                    vertical: 12,
                  ),
                  itemCount: messages.length,
                  itemBuilder: (context, index) {
                    final msg = messages[index];
                    final isMe = msg.senderId == auth.user?.uid;
                    return _buildMessageBubble(msg, isMe, isMobile);
                  },
                );
              },
            ),
          ),

          // Input area
          Container(
            color: const Color(0xFF1A2632),
            child: SafeArea(
              child: isResponder
                  ? _buildFreeTextInput(isMobile)
                  : _buildPredefinedInput(isMobile),
            ),
          ),
        ],
      ),
    );
  }

  // ── Responders: free text input ──

  Widget _buildFreeTextInput(bool isMobile) {
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: isMobile ? 10 : 16,
        vertical: 8,
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _messageController,
              style: const TextStyle(color: Colors.white, fontSize: 14),
              decoration: InputDecoration(
                hintText: 'Type a message...',
                hintStyle: TextStyle(color: Colors.grey.shade500),
                filled: true,
                fillColor: const Color(0xFF0F1923),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide.none,
                ),
              ),
              onSubmitted: (text) => _sendMessage(text),
            ),
          ),
          const SizedBox(width: 8),
          CircleAvatar(
            backgroundColor: Colors.blueAccent,
            radius: 22,
            child: IconButton(
              icon: const Icon(Icons.send, color: Colors.white, size: 20),
              onPressed: () => _sendMessage(_messageController.text),
            ),
          ),
        ],
      ),
    );
  }

  // ── Citizens: predefined messages only ──

  Widget _buildPredefinedInput(bool isMobile) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(
            left: isMobile ? 12 : 16,
            top: 8,
            bottom: 4,
          ),
          child: Text(
            'Select a message:',
            style: TextStyle(
              color: Colors.grey.shade500,
              fontSize: 11,
            ),
          ),
        ),
        SizedBox(
          height: 44,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: isMobile ? 10 : 16),
            itemCount: _predefinedMessages.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final msg = _predefinedMessages[index];
              return ActionChip(
                label: Text(
                  msg,
                  style: const TextStyle(fontSize: 12, color: Colors.white),
                ),
                backgroundColor: const Color(0xFF0F1923),
                side: BorderSide(
                    color: Colors.blueAccent.withValues(alpha: 0.3)),
                onPressed: () => _sendMessage(msg, type: 'predefined'),
              );
            },
          ),
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  // ── Message bubble ──

  Widget _buildMessageBubble(ChatMessage msg, bool isMe, bool isMobile) {
    final maxWidth = isMobile ? 260.0 : 400.0;

    if (msg.type == 'location' && msg.lat != null && msg.lon != null) {
      return _buildLocationBubble(msg, isMe, maxWidth);
    }

    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        constraints: BoxConstraints(maxWidth: maxWidth),
        decoration: BoxDecoration(
          color: isMe
              ? Colors.blueAccent.withValues(alpha: 0.25)
              : const Color(0xFF1A2632),
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(14),
            topRight: const Radius.circular(14),
            bottomLeft: Radius.circular(isMe ? 14 : 4),
            bottomRight: Radius.circular(isMe ? 4 : 14),
          ),
          border: Border.all(
            color: isMe
                ? Colors.blueAccent.withValues(alpha: 0.3)
                : const Color(0xFF2A3A4A),
          ),
        ),
        child: Column(
          crossAxisAlignment:
              isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            if (!isMe)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  msg.senderName,
                  style: TextStyle(
                    color: Colors.blueAccent.withValues(alpha: 0.8),
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            Text(
              msg.text,
              style: const TextStyle(color: Colors.white, fontSize: 14),
            ),
            const SizedBox(height: 4),
            Text(
              '${msg.createdAt.hour.toString().padLeft(2, '0')}:${msg.createdAt.minute.toString().padLeft(2, '0')}',
              style: TextStyle(
                color: Colors.grey.shade600,
                fontSize: 10,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLocationBubble(
      ChatMessage msg, bool isMe, double maxWidth) {
    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        constraints: BoxConstraints(maxWidth: maxWidth),
        decoration: BoxDecoration(
          color: const Color(0xFF1A2632),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: Colors.green.withValues(alpha: 0.3),
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => _openLocationInMap(msg.lat!, msg.lon!),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.green.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child:
                      const Icon(Icons.location_on, color: Colors.green, size: 20),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!isMe)
                        Text(
                          msg.senderName,
                          style: TextStyle(
                            color: Colors.blueAccent.withValues(alpha: 0.8),
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      const Text(
                        'Location shared',
                        style: TextStyle(
                          color: Colors.green,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        '${msg.lat!.toStringAsFixed(5)}, ${msg.lon!.toStringAsFixed(5)}',
                        style: TextStyle(
                          color: Colors.grey.shade400,
                          fontSize: 11,
                        ),
                      ),
                      Text(
                        'Tap to open in Google Maps',
                        style: TextStyle(
                          color: Colors.green.withValues(alpha: 0.6),
                          fontSize: 10,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
