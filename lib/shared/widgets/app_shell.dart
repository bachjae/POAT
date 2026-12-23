/// Bottom-tab shell: Home · Progress · Profile.
library;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';

class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.shell});

  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context) {
    // Home is on court; the other tabs are on paper.
    final onCourt = shell.currentIndex == 0;
    final on = onCourt ? RcColors.paper : RcColors.court;
    final off = onCourt ? RcColors.haze : RcColors.inkDim;
    return Scaffold(
      body: shell,
      bottomNavigationBar: NavigationBarTheme(
        data: NavigationBarThemeData(
          iconTheme: WidgetStateProperty.resolveWith(
            (states) => IconThemeData(
              size: 28,
              color: states.contains(WidgetState.selected) ? on : off,
            ),
          ),
          labelTextStyle: WidgetStateProperty.resolveWith(
            (states) => RcType.caption.copyWith(
              color: states.contains(WidgetState.selected) ? on : off,
              fontWeight: states.contains(WidgetState.selected)
                  ? FontWeight.w700
                  : FontWeight.w500,
            ),
          ),
        ),
        child: NavigationBar(
          selectedIndex: shell.currentIndex,
          onDestinationSelected: (i) =>
              shell.goBranch(i, initialLocation: i == shell.currentIndex),
          backgroundColor: onCourt ? RcColors.court : RcColors.paper,
          elevation: 0,
          indicatorColor: Colors.transparent,
          height: 68,
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.sports_tennis),
              label: 'Home',
            ),
            NavigationDestination(
              icon: Icon(Icons.show_chart),
              label: 'Progress',
            ),
            NavigationDestination(
              icon: Icon(Icons.person_outline),
              selectedIcon: Icon(Icons.person),
              label: 'Profile',
            ),
          ],
        ),
      ),
    );
  }
}
