import 'package:flutter/material.dart';

import '../theme/layout.dart';
import '../widgets/glass.dart';
import '../widgets/glass_nav_bar.dart';
import 'history_screen.dart';
import 'home_screen.dart';
import 'routines_screen.dart';
import 'trends_screen.dart';

enum AppTab { home, routines, history, trends }

/// Tab container: floating glass tab bar on phones, glass side rail on
/// tablets (expanded width).
class MainShell extends StatefulWidget {
  const MainShell({super.key});

  /// Switch tabs from anywhere below the shell (e.g. Home -> Routines).
  static void goTo(BuildContext context, AppTab tab) =>
      context.findAncestorStateOfType<_MainShellState>()?._select(tab.index);

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _index = 0;

  static const _items = [
    NavItem(Icons.home_outlined, Icons.home_rounded, 'Home'),
    NavItem(Icons.list_alt_outlined, Icons.list_alt_rounded, 'Routines'),
    NavItem(Icons.calendar_month_outlined, Icons.calendar_month_rounded, 'History'),
    NavItem(Icons.insights_outlined, Icons.insights_rounded, 'Trends'),
  ];

  void _select(int i) {
    if (i != _index) setState(() => _index = i);
  }

  @override
  Widget build(BuildContext context) {
    final rail = context.useNavRail;
    return GlassScaffold(
      sideRail: rail
          ? GlassNavRail(items: _items, index: _index, onChanged: _select)
          : null,
      body: IndexedStack(
        index: _index,
        children: const [
          HomeScreen(),
          RoutinesScreen(),
          HistoryScreen(),
          TrendsScreen(),
        ],
      ),
      navigationBar: rail
          ? null
          : GlassNavBar(items: _items, index: _index, onChanged: _select),
    );
  }
}
