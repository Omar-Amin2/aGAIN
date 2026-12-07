import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/coach_streams.dart';
import '../state/live_workout.dart';
import '../state/pro_controller.dart';
import '../state/app_tab.dart';
import '../state/settings_controller.dart';
import '../state/shell_tabs.dart';
import '../theme/layout.dart';
import '../widgets/adaptive.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/glass_nav_bar.dart';
import '../widgets/settings_button.dart';
import '../widgets/workout_bar.dart';
import '../widgets/sync_widgets.dart';
import 'coach/clients_screen.dart';
import 'home_screen.dart';
import 'progress_screen.dart';
import 'routines_screen.dart';
import 'trends_screen.dart';
import '../l10n/l10n.dart';

export 'progress_screen.dart' show ProgressSegment;
export '../state/app_tab.dart';

/// Tab container: floating glass tab bar on phones, a glass
/// [NavigationRail] from 600 dp. Settings is a gear ([SettingsButton]) on
/// Home's header on a phone and at the foot of the rail on a tablet (only
/// there, so a tablet's Home has one gear); the Programs tab gets a
/// floating button on Android (Create). The exercise library is the
/// Programs header's Exercises, a page over the tabs (owner, 5 Dec).
///
/// A workout open but not on screen (minimised, or left open when the app
/// was closed) has the workout-in-progress bar ([WorkoutInProgressBar],
/// UX round 2) docked above the tab bar on every tab, alone at the bottom
/// beside the rail. It is part of the bottom bar, so the tab pages' list
/// ends (`navClearance`), the floating button and snackbars all keep
/// clear of it. It is the one way back into the workout and to discard
/// it: Home's and History's banners, and History's badge, went with it.
///
/// Android's Back on Programs or Progress (any of its pages)
/// goes to Home first; from Home it leaves the app (the start tab first, as
/// most bottom-tab apps do). Screens pushed over the tabs pop first as ever.
/// Should the shell's route ever get a drawer or a persistent bottom sheet,
/// its open state has to go into the [PopScope]'s `canPop`: a blocked pop
/// is decided before the route's local history, so Back wouldn't close it.
///
/// A tap on the tab already shown scrolls it to its top (Progress: the page
/// shown, History, Trends or Measures), as most apps do. Each tab's list,
/// and each Progress page's, is its own [PrimaryScrollController], so iOS's
/// tap on the status bar scrolls only the one shown. Never from a drag of the tab bar's lens, nor
/// from [MainShell.goTo].
///
/// When the app comes back from the background to the tabs, Pro asks the
/// store again (a renewal or refund made elsewhere) and lets it show a
/// billing problem. Never while a workout, or any other screen, is open over
/// the tabs (a minimised workout counts), and never on History or Measures.
///
/// A coach with at least one client has a 4th tab, Clients
/// ([AppTab.clients]); it goes with their last client, and Home shows if it
/// was the tab open.
class MainShell extends StatefulWidget {
  const MainShell({super.key});

  /// Switch tabs from anywhere below the shell (e.g. Home -> Routines).
  static void goTo(BuildContext context, AppTab tab) =>
      context.findAncestorStateOfType<_MainShellState>()?._select(tab.index);

  /// The Progress tab on [segment] (Home's "See all": History).
  static void openProgress(BuildContext context, ProgressSegment segment) {
    final shell = context.findAncestorStateOfType<_MainShellState>();
    if (shell == null) return;
    shell._progress.show(segment);
    shell._select(AppTab.progress.index);
  }

  /// Trends on [section] (Home's This week: the goals, the weekly chart):
  /// its tab, or from 840 dp its card brought into view.
  static void openTrends(BuildContext context, TrendsSection section) {
    final shell = context.findAncestorStateOfType<_MainShellState>();
    if (shell == null) return;
    shell._progress.trends.show(section);
    openProgress(context, ProgressSegment.trends);
  }

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> with WidgetsBindingObserver {
  int _index = 0;
  var _clientsOpened = false;
  late final _progress = ProgressTabController(context.read<SettingsController>().progressSegment);

  /// Built once: the shell's rebuilds (a page switched) rebuild none of its
  /// pages.
  late final _progressTab = ProgressScreen(controller: _progress);

  /// Each tab's lists, in [AppTab] order (their [PrimaryScrollController]);
  /// Progress's pages have theirs ([ProgressTabController.scrolls]).
  final _scrolls = [for (final _ in AppTab.values) ScrollController()];

  late final ShellTabs _shellTabs = context.read<ShellTabs>();

  /// The list the re-tap and the status bar scroll on tab [i].
  ScrollController _scrollOf(int i) => i == AppTab.progress.index ? _progress.scroll : _scrolls[i];

  /// The app really left the screen (paused or hidden). A system prompt,
  /// such as the notification permission, or Control Center only makes it
  /// inactive, and coming back from that isn't a return from the background.
  var _wasInBackground = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // The status bar's list and the floating button follow the page.
    _progress.segment.addListener(_pageChanged);
    // A tab asked for from elsewhere, before the shell was built or since.
    _index = _shellTabs.take()?.index ?? _index;
    _shellTabs.addListener(_asked);
  }

  void _asked() {
    final tab = _shellTabs.take();
    if (tab != null) _select(tab.index);
  }

  void _pageChanged() {
    if (_index == AppTab.progress.index) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _shellTabs.removeListener(_asked);
    _progress.dispose();
    for (final c in _scrolls) {
      c.dispose();
    }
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
    final place = _index == AppTab.progress.index
        ? _progress.segment.value.upsellPlace
        : AppTab.values[_index].upsellPlace;
    if (place == null) return;
    await pro.showStoreMessages(place: place);
  }

  // Cupertino glyphs on iOS, Material elsewhere; Progress has Trends'
  // chart. No badge on Progress for an unfinished workout: the workout bar
  // above the tabs says so on every tab (UX round 2).
  static List<NavItem> _items({required bool clients}) => [
        NavItem(AppIcons.home, AppIcons.homeSelected, tr('Home')),
        // Programs (owner, 5 Dec: Routines went); the same icon.
        NavItem(AppIcons.routines, AppIcons.routinesSelected, tr('Programs')),
        NavItem(AppIcons.trends, AppIcons.trendsSelected, tr('Progress')),
        if (clients) NavItem(AppIcons.clients, AppIcons.clientsSelected, tr('Clients')),
      ];

  void _select(int i) {
    if (i != _index) setState(() => _index = i);
  }

  /// A tab tapped: another one shows, the one shown goes to its top.
  void _tap(int i) => i == _index ? _reselect(i) : _select(i);

  void _reselect(int i) => scrollListToTop(context, _scrollOf(i));

  @override
  Widget build(BuildContext context) {
    final rail = context.useNavRail;
    final coaching = context.select<List<ClientSummary>?, bool>((c) => c != null && c.isNotEmpty);
    // The tab shown left the bar (the last client removed, or signed out).
    if (!coaching && _index == AppTab.clients.index) _index = AppTab.home.index;
    // Built the first time it shows: its rows read each client's week.
    _clientsOpened = coaching && (_clientsOpened || _index == AppTab.clients.index);
    final items = _items(clients: coaching);
    // In [AppTab] order.
    final tabs = [
      const HomeScreen(),
      const RoutinesScreen(),
      _progressTab,
      if (_clientsOpened) const ClientsScreen(tab: true) else const SizedBox.shrink(),
    ];
    // Back on another tab goes to Home first (see the class doc).
    return PopScope(
      canPop: _index == AppTab.home.index,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _select(AppTab.home.index);
      },
      // What a sync reports (a workout continued elsewhere, a routine
      // overwritten) shows over whatever is open, from here.
      child: SyncFeedback(child: PrimaryScrollController(
        // The status bar's tap (iOS) scrolls the tab shown (Progress: its
        // page shown).
        controller: _scrollOf(_index),
        child: GlassScaffold(
          floatingActionButton: switch (AppTab.values[_index]) {
            AppTab.routines when RoutinesFab.shown => const RoutinesFab(),
            AppTab.progress
                when ProgressFab.shown && _progress.segment.value == ProgressSegment.measures =>
              ProgressFab(controller: _progress),
            _ => null,
          },
          // The rail scrolls in a short window: on its own controller, not
          // the tab's.
          sideRail: rail
              ? PrimaryScrollController.none(
                  child: GlassNavRail(
                    items: items,
                    index: _index,
                    onChanged: _tap,
                    trailing: const SettingsButton(),
                  ),
                )
              : null,
          body: IndexedStack(
            index: _index,
            children: [
              for (var i = 0; i < tabs.length; i++)
                PrimaryScrollController(controller: _scrolls[i], child: tabs[i]),
            ],
          ),
          // The workout bar sits in the bottom bar's slot, so the body's bottom
          // padding counts it; beside the rail it is the slot's only content
          // (nothing while no workout is open).
          navigationBar: PrimaryScrollController.none(
            child: rail
                ? const WorkoutInProgressBar(alone: true)
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const WorkoutInProgressBar(),
                      GlassNavBar(
                        items: items,
                        index: _index,
                        onChanged: _select,
                        onReselect: () => _reselect(_index),
                      ),
                    ],
                  ),
          ),
        ),
      )),
    );
  }
}
