import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/history_store.dart';
import '../theme/layout.dart';
import '../widgets/adaptive.dart';
import '../widgets/glass.dart';
import '../widgets/glass_nav_bar.dart';
import '../widgets/main_drawer.dart';
import 'history_screen.dart';
import 'home_screen.dart';
import 'routines_screen.dart';
import 'trends_screen.dart';

enum AppTab { home, routines, history, trends }

/// Tab container: floating glass tab bar on phones, a glass
/// [NavigationRail] from 600 dp. The [MainDrawer] (end drawer) holds the
/// places that aren't tabs; the Routines tab gets a floating "New …"
/// button on Android.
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
  final _routines = RoutinesTabController();

  @override
  void dispose() {
    _routines.dispose();
    super.dispose();
  }

  // Cupertino glyphs on iOS, Material elsewhere. History carries a badge
  // while a workout is unfinished.
  static List<NavItem> _items({required bool unfinished}) => [
        NavItem(AppIcons.home, AppIcons.homeSelected, 'Home'),
        NavItem(AppIcons.routines, AppIcons.routinesSelected, 'Routines'),
        NavItem(AppIcons.history, AppIcons.historySelected, 'History',
            badge: unfinished ? 'unfinished workout' : null),
        NavItem(AppIcons.trends, AppIcons.trendsSelected, 'Trends'),
      ];

  void _select(int i) {
    if (i != _index) setState(() => _index = i);
  }

  void _openExercises() {
    _routines.show(RoutinesSection.exercises);
    _select(AppTab.routines.index);
  }

  @override
  Widget build(BuildContext context) {
    final rail = context.useNavRail;
    final unfinished = context.select<HistoryStore, bool>((h) => h.inProgress.isNotEmpty);
    final items = _items(unfinished: unfinished);
    return GlassScaffold(
      endDrawer: MainDrawer(onOpenExercises: _openExercises),
      floatingActionButton: _index == AppTab.routines.index && RoutinesFab.shown
          ? RoutinesFab(controller: _routines)
          : null,
      sideRail: rail
          ? GlassNavRail(
              items: items,
              index: _index,
              onChanged: _select,
              trailing: const MenuAvatarButton(size: 40),
            )
          : null,
      body: IndexedStack(
        index: _index,
        children: [
          const HomeScreen(),
          RoutinesScreen(controller: _routines),
          const HistoryScreen(),
          const TrendsScreen(),
        ],
      ),
      navigationBar: rail
          ? null
          : GlassNavBar(items: items, index: _index, onChanged: _select),
    );
  }
}
