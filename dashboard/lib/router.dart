import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'providers/auth_provider.dart';
import 'screens/alert_broadcast_screen.dart';
import 'screens/crowd_monitor_screen.dart';
import 'screens/dashboard_screen.dart';
import 'screens/environment_screen.dart';
import 'screens/login_screen.dart';
import 'screens/lost_persons_screen.dart';
import 'screens/signup_screen.dart';
import 'screens/sos_management_screen.dart';
import 'screens/chat_screen.dart';
import 'screens/chats_list_screen.dart';
import 'screens/profile_screen.dart';
import 'screens/safe_route_screen.dart';
import 'screens/user_management_screen.dart';
import 'widgets/app_scaffold.dart';

final GlobalKey<NavigatorState> _rootNavigatorKey = GlobalKey<NavigatorState>();
final GlobalKey<NavigatorState> _shellNavigatorKey = GlobalKey<NavigatorState>();

GoRouter createRouter(AuthProvider authProvider) {
  return GoRouter(
    navigatorKey: _rootNavigatorKey,
    initialLocation: '/crowd',
    refreshListenable: authProvider,
    redirect: (BuildContext context, GoRouterState state) {
      final isAuthenticated = authProvider.isAuthenticated;
      final isLoading = authProvider.isLoading;
      final role = authProvider.role;
      final isAuthRoute = state.matchedLocation == '/login' ||
          state.matchedLocation == '/signup';

      if (isLoading) return null;

      if (!isAuthenticated && !isAuthRoute) {
        return '/login';
      }

      if (isAuthenticated) {
        if (isAuthRoute) {
          return role == 'citizen' ? '/crowd' : '/dashboard';
        }
        
        // Redirect citizens away from dashboard if they somehow get there
        if (state.matchedLocation == '/dashboard' && role == 'citizen') {
          return '/crowd';
        }
      }

      return null;
    },
    routes: [
      GoRoute(
        path: '/login',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) => const LoginScreen(),
      ),
      GoRoute(
        path: '/signup',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) => const SignupScreen(),
      ),
      ShellRoute(
        navigatorKey: _shellNavigatorKey,
        builder: (context, state, child) => AppScaffold(child: child),
        routes: [
          GoRoute(
            path: '/dashboard',
            builder: (context, state) => const DashboardScreen(),
          ),
          GoRoute(
            path: '/sos',
            builder: (context, state) => const SOSManagementScreen(),
          ),
          GoRoute(
            path: '/crowd',
            builder: (context, state) => const CrowdMonitorScreen(),
          ),
          GoRoute(
            path: '/environment',
            builder: (context, state) => const EnvironmentScreen(),
          ),
          GoRoute(
            path: '/safe-route',
            builder: (context, state) => const SafeRouteScreen(),
          ),
          GoRoute(
            path: '/lost-persons',
            builder: (context, state) => const LostPersonsScreen(),
          ),
          GoRoute(
            path: '/alerts',
            builder: (context, state) => const AlertBroadcastScreen(),
          ),
          GoRoute(
            path: '/users',
            builder: (context, state) => const UserManagementScreen(),
          ),
          GoRoute(
            path: '/profile',
            builder: (context, state) => const ProfileScreen(),
          ),
          GoRoute(
            path: '/chats',
            builder: (context, state) => const ChatsListScreen(),
          ),
        ],
      ),
      GoRoute(
        path: '/chat/:chatId',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) => ChatScreen(
          chatId: state.pathParameters['chatId']!,
        ),
      ),
    ],
  );
}
