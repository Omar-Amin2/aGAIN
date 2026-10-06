import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/upsell_policy.dart';
import '../state/pro_controller.dart';
import '../theme/layout.dart';
import '../widgets/glass.dart';
import '../widgets/glass_nav_bar.dart';
import 'history_screen.dart';
import 'home_screen.dart';
import 'routines_screen.dart';
import 'trends_screen.dart';

enum AppTab {
  home(UpsellPlace.home),
  routines(UpsellPlace.routines),
  history(UpsellPlace.history),
  trends(UpsellPlace.trends);

  const AppTab(this.upsellPlace);

  /// Where the tab sits in the no-nagging rules (History is a never-place).
  final UpsellPlace upsellPlace;
}

/// Tab container: floating glass tab bar on phones, glass side rail on
/// tablets (expanded width).
///
/// When the app comes back from the background to the tabs, Pro asks the
/// store again (a renewal or refund made elsewhere) and lets it show a
/// billing problem. Never while a workout, or any other screen, is open over
/// the tabs, and never on History.
class MainShell extends StatefulWidget {
  const MainShell({super.key});

  /// Switch tabs from anywhere below the shell (e.g. Home -> Routines).
  static void goTo(BuildContext context, AppTab tab) =>
      context.findAncestorStateOfType<_MainShellState>()?._select(tab.index);

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> with WidgetsBindingObserver {
  int _index = 0;

  /// The app really left the screen (paused or hidden). A system prompt,
  /// such as the notification permission, or Control Center only makes it
  /// inactive, and coming back from that isn't a return from the background.
  var _wasInBackground = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused || AppLifecycleState.hidden:
        _wasInBackground = true;
      case AppLifecycleState.resumed when _wasInBackground:
        _wasInBackground = false;
        unawaited(_backFromBackground());
      default:
    }
  }

  /// The workout opens as a route over the tabs, so "the tabs are on top"
  /// means no workout, and no other screen, is open.
  bool get _tabsOnTop => mounted && (ModalRoute.of(context)?.isCurrent ?? true);

  Future<void> _backFromBackground() async {
    if (!_tabsOnTop) return;
    final pro = context.read<ProController>();
    await pro.refresh();
    // The store can take a while to answer. Look again at where the lifter
    // is now, so a message never lands on a workout or History opened
    // meanwhile.
    if (!_tabsOnTop) return;
    await pro.showStoreMessages(place: AppTab.values[_index].upsellPlace);
  }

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
