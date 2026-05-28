import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

/// FCM push notification service.
///
/// Responsibilities:
///  - Request notification permissions.
///  - Obtain and persist the FCM registration token in Firestore.
///  - Listen for token refreshes and update Firestore accordingly.
///  - Expose foreground message stream so the UI layer can show a SnackBar or
///    local notification.
///  - Topic subscribe/unsubscribe helpers.
class NotificationService {
  final FirebaseMessaging _messaging;
  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;

  StreamSubscription<RemoteMessage>? _foregroundSub;
  StreamSubscription<String>? _tokenRefreshSub;
  StreamSubscription<User?>? _authSub;
  String? _subscribedUserTopic;

  /// Controller that broadcasts foreground messages to the UI.
  final StreamController<RemoteMessage> _messageController =
      StreamController<RemoteMessage>.broadcast();

  /// Stream of foreground [RemoteMessage]s for the UI to react to.
  Stream<RemoteMessage> get onMessage => _messageController.stream;

  /// The last known FCM token, or `null` if not yet obtained.
  String? _token;
  String? get token => _token;

  NotificationService({
    FirebaseMessaging? messaging,
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
  })  : _messaging = messaging ?? FirebaseMessaging.instance,
        _firestore = firestore ?? FirebaseFirestore.instance,
        _auth = auth ?? FirebaseAuth.instance;

  // ---------------------------------------------------------------------------
  // Initialization
  // ---------------------------------------------------------------------------

  /// Call once at app startup (after Firebase.initializeApp).
  ///
  /// 1. Requests permission.
  /// 2. Retrieves the FCM token and saves it.
  /// 3. Listens for token refresh.
  /// 4. Starts forwarding foreground messages via [onMessage].
  Future<void> initialize() async {
    // 1. Request permission (iOS/macOS/web show a prompt; Android auto-grants
    //    on API < 33, shows a prompt on 33+).
    final settings = await _messaging.requestPermission(
      alert: true,
      badge: true,
      sound: true,
      provisional: false,
    );

    if (settings.authorizationStatus == AuthorizationStatus.denied) {
      return; // User explicitly denied – nothing more we can do.
    }

    // 2. Get token and persist.
    _token = await _messaging.getToken();
    await _saveTokenToFirestore(_token);

    // 3. Token refresh listener.
    _tokenRefreshSub = _messaging.onTokenRefresh.listen((newToken) async {
      _token = newToken;
      await _saveTokenToFirestore(newToken);
    });

    // 4. Foreground messages.
    _foregroundSub =
        FirebaseMessaging.onMessage.listen((RemoteMessage message) {
      _messageController.add(message);
    });

    _authSub = _auth.authStateChanges().listen((user) async {
      await _syncUserTopic(user?.uid);
      await _saveTokenToFirestore(_token);
    });
    await _syncUserTopic(_auth.currentUser?.uid);
  }

  // ---------------------------------------------------------------------------
  // Topic management
  // ---------------------------------------------------------------------------

  /// Subscribe to a topic (e.g. `city_Pune`, `role_admin`, `all_users`).
  Future<void> subscribeTopic(String topic) async {
    final sanitized = _sanitizeTopic(topic);
    await _messaging.subscribeToTopic(sanitized);
  }

  /// Unsubscribe from a topic.
  Future<void> unsubscribeTopic(String topic) async {
    final sanitized = _sanitizeTopic(topic);
    await _messaging.unsubscribeFromTopic(sanitized);
  }

  /// Convenience: subscribe to the standard set of topics for a user.
  ///
  /// Call after login once you know the user's city and role.
  Future<void> subscribeDefaults({
    required String city,
    required String role,
  }) async {
    await Future.wait([
      subscribeTopic('all_users'),
      subscribeTopic('city_$city'),
      subscribeTopic('role_$role'),
    ]);
  }

  /// Convenience: unsubscribe from the standard set of topics.
  ///
  /// Call on logout.
  Future<void> unsubscribeDefaults({
    required String city,
    required String role,
  }) async {
    await Future.wait([
      unsubscribeTopic('all_users'),
      unsubscribeTopic('city_$city'),
      unsubscribeTopic('role_$role'),
    ]);
  }

  // ---------------------------------------------------------------------------
  // Static handler for background messages
  // ---------------------------------------------------------------------------

  /// Register this as the background message handler:
  /// ```dart
  /// FirebaseMessaging.onBackgroundMessage(
  ///   NotificationService.backgroundHandler,
  /// );
  /// ```
  ///
  /// Must be a top-level or static function.
  static Future<void> backgroundHandler(RemoteMessage message) async {
    // Background messages are handled by the system tray automatically.
    // Add custom logic here if needed (e.g. local DB writes).
  }

  // ---------------------------------------------------------------------------
  // Cleanup
  // ---------------------------------------------------------------------------

  /// Cancel listeners and close streams.  Call when the app disposes.
  void dispose() {
    _foregroundSub?.cancel();
    _tokenRefreshSub?.cancel();
    _authSub?.cancel();
    _messageController.close();
  }

  // ---------------------------------------------------------------------------
  // Internals
  // ---------------------------------------------------------------------------

  /// Persist the FCM token in the authenticated user's Firestore document.
  Future<void> _saveTokenToFirestore(String? token) async {
    if (token == null) return;

    final uid = _auth.currentUser?.uid;
    if (uid == null) return;

    await _firestore.collection('users').doc(uid).set(
      {
        'fcmToken': token,
        'fcmTokenUpdatedAt': FieldValue.serverTimestamp(),
      },
      SetOptions(merge: true),
    );
  }

  /// FCM topic names must match `[a-zA-Z0-9-_.~%]+`.
  /// Replace any disallowed characters with underscores.
  String _sanitizeTopic(String topic) {
    return topic.replaceAll(RegExp(r'[^a-zA-Z0-9\-_.~%]'), '_');
  }

  Future<void> _syncUserTopic(String? uid) async {
    final nextTopic = uid == null ? null : _sanitizeTopic('user_$uid');
    if (_subscribedUserTopic == nextTopic) return;

    if (_subscribedUserTopic != null) {
      await _messaging.unsubscribeFromTopic(_subscribedUserTopic!);
    }

    _subscribedUserTopic = nextTopic;
    if (_subscribedUserTopic != null) {
      await _messaging.subscribeToTopic(_subscribedUserTopic!);
    }
  }
}
