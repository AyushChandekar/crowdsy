import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../providers/auth_provider.dart';
import '../providers/theme_provider.dart';
import '../theme.dart';

class AppScaffold extends StatelessWidget {
  final Widget child;

  const AppScaffold({super.key, required this.child});

  static const List<_NavDestination> _baseDestinations = [
    _NavDestination(
      icon: Icons.bar_chart_rounded,
      label: 'Stats',
      path: '/dashboard',
    ),
    _NavDestination(
      icon: Icons.groups_rounded,
      label: 'Crowd',
      path: '/crowd',
    ),
    _NavDestination(
      icon: Icons.cloud_rounded,
      label: 'Weather',
      path: '/environment',
    ),
    _NavDestination(
      icon: Icons.sos_rounded,
      label: 'SOS',
      path: '/sos',
    ),
    _NavDestination(
      icon: Icons.person_search_rounded,
      label: 'Lost',
      path: '/lost-persons',
    ),
    _NavDestination(
      icon: Icons.chat_rounded,
      label: 'Chats',
      path: '/chats',
    ),
    _NavDestination(
      icon: Icons.campaign_rounded,
      label: 'Alerts',
      path: '/alerts',
    ),
  ];

  static const _adminDestination = _NavDestination(
    icon: Icons.admin_panel_settings_rounded,
    label: 'Users',
    path: '/users',
  );

  List<_NavDestination> _getDestinations(String role) {
    List<_NavDestination> destinations = List.from(_baseDestinations);

    // Hide Dashboard for citizens
    if (role == 'citizen') {
      destinations.removeWhere((d) => d.path == '/dashboard');
    }

    if (role == 'admin') {
      destinations.add(_adminDestination);
    }
    return destinations;
  }

  int _getSelectedIndex(BuildContext context, List<_NavDestination> destinations) {
    final location = GoRouterState.of(context).matchedLocation;
    for (int i = 0; i < destinations.length; i++) {
      if (location.startsWith(destinations[i].path)) {
        return i;
      }
    }
    return 0;
  }

  void _onDestinationSelected(BuildContext context, int index, List<_NavDestination> destinations) {
    context.go(destinations[index].path);
  }

  @override
  Widget build(BuildContext context) {
    final auth = Provider.of<AuthProvider>(context);
    final destinations = _getDestinations(auth.role);
    final selectedIndex = _getSelectedIndex(context, destinations);
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isMobile = screenWidth < 600;
    final isExpanded = screenWidth >= 1200;

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: Theme.of(context)
                    .colorScheme
                    .primary
                    .withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(
                Icons.security_rounded,
                color: Theme.of(context).colorScheme.primary,
                size: isMobile ? 18 : 22,
              ),
            ),
            const SizedBox(width: 10),
            Text(
              'Crowdsy',
              style: TextStyle(fontSize: isMobile ? 18 : 22),
            ),
          ],
        ),
        actions: [
          Consumer<ThemeProvider>(
            builder: (context, theme, _) {
              return IconButton(
                icon: Icon(
                  theme.isDark
                      ? Icons.light_mode_rounded
                      : Icons.dark_mode_rounded,
                ),
                tooltip: theme.isDark
                    ? 'Switch to light theme'
                    : 'Switch to dark theme',
                onPressed: theme.toggle,
              );
            },
          ),
          Consumer<AuthProvider>(
            builder: (context, auth, _) {
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!isMobile && auth.user?.email != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            auth.user!.email!,
                            style: TextStyle(
                              fontSize: 13,
                              color: context.palette.textSecondary,
                            ),
                          ),
                          Text(
                            auth.role.toUpperCase(),
                            style: TextStyle(
                              fontSize: 11,
                              color: Theme.of(context).colorScheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  IconButton(
                    icon: const Icon(Icons.account_circle_rounded),
                    tooltip: 'Profile',
                    onPressed: () => context.go('/profile'),
                  ),
                  IconButton(
                    icon: const Icon(Icons.logout_rounded),
                    tooltip: 'Logout',
                    onPressed: () => auth.logout(),
                  ),
                  const SizedBox(width: 4),
                ],
              );
            },
          ),
        ],
      ),
      body: isMobile
          ? child
          : Row(
              children: [
                NavigationRail(
                  extended: isExpanded,
                  selectedIndex: selectedIndex,
                  onDestinationSelected: (index) =>
                      _onDestinationSelected(context, index, destinations),
                  leading: isExpanded
                      ? const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: Divider(),
                        )
                      : const SizedBox(height: 8),
                  destinations: destinations
                      .map(
                        (d) => NavigationRailDestination(
                          icon: Icon(d.icon),
                          selectedIcon: Icon(d.icon),
                          label: Text(d.label),
                        ),
                      )
                      .toList(),
                ),
                const VerticalDivider(thickness: 1, width: 1),
                Expanded(child: child),
              ],
            ),
      bottomNavigationBar: isMobile
          ? NavigationBar(
              selectedIndex: selectedIndex,
              onDestinationSelected: (index) =>
                  _onDestinationSelected(context, index, destinations),
              backgroundColor: context.palette.panel,
              indicatorColor:
                  Theme.of(context).colorScheme.primary.withValues(alpha: 0.2),
              height: 65,
              labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
              destinations: destinations
                  .map(
                    (d) => NavigationDestination(
                      icon: Icon(d.icon, size: 22),
                      selectedIcon: Icon(d.icon,
                          size: 22,
                          color: Theme.of(context).colorScheme.primary),
                      label: d.label,
                    ),
                  )
                  .toList(),
            )
          : null,
    );
  }
}

class _NavDestination {
  final IconData icon;
  final String label;
  final String path;

  const _NavDestination({
    required this.icon,
    required this.label,
    required this.path,
  });
}
