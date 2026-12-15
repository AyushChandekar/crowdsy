import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'config/firebase_options.dart';
import 'providers/auth_provider.dart';
import 'providers/theme_provider.dart';
import 'router.dart';
import 'services/notification_service.dart';
import 'services/location_tracking_service.dart';
import 'theme.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
  } catch (_) {
    // Already initialized
  }

  // Push notifications are mobile-only: the web build has no VAPID key or
  // firebase-messaging-sw.js, so FirebaseMessaging.getToken() throws there.
  // This must never block the first frame, or the app renders a blank page.
  if (!kIsWeb) {
    try {
      await NotificationService().initialize();
    } catch (_) {
      // Notifications unavailable — continue without them.
    }
  }

  runApp(const CrowdNaviaDashboard());
}

class CrowdNaviaDashboard extends StatefulWidget {
  const CrowdNaviaDashboard({super.key});

  @override
  State<CrowdNaviaDashboard> createState() => _CrowdNaviaDashboardState();
}

class _CrowdNaviaDashboardState extends State<CrowdNaviaDashboard> {
  late final AuthProvider _authProvider;
  late final GoRouter _router;

  @override
  void initState() {
    super.initState();
    _authProvider = AuthProvider();
    _router = createRouter(_authProvider);
  }

  @override
  void dispose() {
    _authProvider.dispose();
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: _authProvider),
        ChangeNotifierProvider(create: (_) => LocationTrackingService()),
        ChangeNotifierProvider(create: (_) => ThemeProvider()),
      ],
      child: Consumer<ThemeProvider>(
        builder: (context, themeProvider, _) {
          return MaterialApp.router(
            title: 'CrowdNavia',
            debugShowCheckedModeBanner: false,
            theme: buildLightTheme(),
            darkTheme: buildDarkTheme(),
            themeMode: themeProvider.themeMode,
            routerConfig: _router,
          );
        },
      ),
    );
  }
}
