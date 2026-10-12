import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/upsell_policy.dart';
import '../state/live_workout.dart';
import '../state/pro_controller.dart';
import '../theme/layout.dart';
import '../widgets/adaptive.dart';
import '../widgets/glass.dart';
import '../widgets/glass_nav_bar.dart';
import '../widgets/main_drawer.dart';
import '../widgets/workout_bar.dart';
import '../widgets/sync_widgets.dart';
import 'history_screen.dart';
import 'home_screen.dart';
import 'routines_screen.dart';
import 'trends_screen.dart';
import '../l10n/l10n.dart';

enum AppTab {
  home(UpsellPlace.home),
  routines(UpsellPlace.routines),
  history(UpsellPlace.history),
  trends(UpsellPlace.trends);

  const AppTab(this.upsellPlace);

  /// Where the tab sits in the no-nagging rules (History is a never-place).
  final UpsellPlace upsellPlace;
}

/// Tab container: floating glass tab bar on phones, a glass
/// [NavigationRail] from 600 dp. The [MainDrawer] (end drawer) holds the
/// places that aren't tabs; the Routines tab gets a floating "New …"
/// button on Android.
///
/// A workout open but not on screen (minimised, or left open when the app
/// was closed) has the workout-in-progress bar ([WorkoutInProgressBar],
/// UX round 2) docked above the tab bar on every tab, alone at the bottom
/// beside the rail. It is part of the bottom bar, so the tab pages' list
/// ends (`navClearance`), the floating button and snackbars all keep
/// clear of it. It is the one way back into the workout and to discard
/// it: Home's and History's banners, and History's badge, went with it.
///
/// When the app comes back from the background to the tabs, Pro asks the
/// store again (a renewal or refund made elsewhere) and lets it show a
/// billing problem. Never while a workout, or any other screen, is open over
/// the tabs (a minimised workout counts), and never on History.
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
  final _routines = RoutinesTabController();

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
    _routines.dispose();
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
  /// means no workout screen, and no other screen, is open. A workout
  /// minimised to the tabs (H11) still goes on, rest timer and all, so it
  /// counts as open too ([LiveWorkout.keeping]).
  bool get _tabsOnTop =>
      mounted &&
      (ModalRoute.of(context)?.isCurrent ?? true) &&
      !(context.read<LiveWorkout?>()?.keeping ?? false);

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

  // Cupertino glyphs on iOS, Material elsewhere. No badge on History for
  // an unfinished workout: the workout bar above the tabs says so on every
  // tab (UX round 2).
  static List<NavItem> _items() => [
        NavItem(AppIcons.home, AppIcons.homeSelected, tr('Home')),
        NavItem(AppIcons.routines, AppIcons.routinesSelected, tr('Routines')),
        NavItem(AppIcons.history, AppIcons.historySelected, tr('History')),
        NavItem(AppIcons.trends, AppIcons.trendsSelected, tr('Trends')),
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
    final items = _items();
    // What a sync reports (a workout continued elsewhere, a routine
    // overwritten) shows over whatever is open, from here.
    return SyncFeedback(child: GlassScaffold(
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
      // The workout bar sits in the bottom bar's slot, so the body's bottom
      // padding counts it; beside the rail it is the slot's only content
      // (nothing while no workout is open).
      navigationBar: rail
          ? const WorkoutInProgressBar(alone: true)
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const WorkoutInProgressBar(),
                GlassNavBar(items: items, index: _index, onChanged: _select),
              ],
            ),
    ));
  }
}
