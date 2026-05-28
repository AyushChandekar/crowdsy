import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'config/firebase_options.dart';
import 'providers/auth_provider.dart';
import 'router.dart';
import 'services/notification_service.dart';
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

  FirebaseMessaging.onBackgroundMessage(NotificationService.backgroundHandler);
  await NotificationService().initialize();

  runApp(const CrowdsyDashboard());
}

class CrowdsyDashboard extends StatefulWidget {
  const CrowdsyDashboard({super.key});

  @override
  State<CrowdsyDashboard> createState() => _CrowdsyDashboardState();
}

class _CrowdsyDashboardState extends State<CrowdsyDashboard> {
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
    return ChangeNotifierProvider.value(
      value: _authProvider,
      child: MaterialApp.router(
        title: 'Crowdsy Admin Dashboard',
        debugShowCheckedModeBanner: false,
        theme: buildDarkTheme(),
        routerConfig: _router,
      ),
    );
  }
}
