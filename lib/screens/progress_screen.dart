import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_routes.dart';
import '../models/body_measurement.dart';
import '../services/upsell_policy.dart';
import '../state/history_store.dart';
import '../state/progress_photo_store.dart';
import '../state/progress_segment_store.dart';
import '../theme/app_theme.dart';
import '../widgets/adaptive.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import 'body_screen.dart';
import 'history_screen.dart';
import 'trends_screen.dart';
import '../l10n/l10n.dart';

/// The Progress tab's pages (owner, 17 Oct: History, Trends and Measures
/// under one tab, the bar down to Home · Routines · Progress). "Progress",
/// not "Profile": the app is guest-first and has no profile.
enum ProgressSegment {
  history('History', UpsellPlace.history),
  trends('Trends', UpsellPlace.trends),
  measures('Measures', null);

  const ProgressSegment(this._label, this.upsellPlace);
  final String _label;
  String get label => tr(_label);

  /// Where the page sits in the no-nagging rules, as when it was a tab or
  /// a screen of its own: History is a never-place (roadmap §5.3), Trends
  /// keeps its place, and Measures, a screen over the tabs until now, where
  /// no store message showed, has none (null: none shows on it).
  final UpsellPlace? upsellPlace;
}

/// What the Progress tab shares with the shell, as Routines' does
/// ([RoutinesTabController]): the page shown, kept on this phone
/// ([ProgressSegmentStore]) so the tab opens where it was left, after a
/// restart too; Trends' section ([TrendsTabController]); Measures' page,
/// whose "Log measurement" the shell's floating button and the header's
/// "+" call; and each page's list.
class ProgressTabController {
  ProgressTabController(this._store)
      : segment = ValueNotifier(ProgressSegment.values.asNameMap()[_store.name] ?? ProgressSegment.history) {
    segment.addListener(() => unawaited(_store.save(segment.value.name)));
  }

  final ProgressSegmentStore _store;

  final ValueNotifier<ProgressSegment> segment;

  final trends = TrendsTabController();

  final measures = GlobalKey<BodyScreenState>();

  /// Each page's lists (its [PrimaryScrollController]), in
  /// [ProgressSegment] order: the shell's re-tap and iOS's status bar
  /// scroll the page shown, and only it.
  final scrolls = [for (final _ in ProgressSegment.values) ScrollController()];

  /// The list of the page shown.
  ScrollController get scroll => scrolls[segment.value.index];

  void show(ProgressSegment s) => segment.value = s;

  /// Measures on [kind]'s chart.
  void showMeasures(MeasurementKind kind) {
    measures.currentState?.showKind(kind);
    show(ProgressSegment.measures);
  }

  /// Measures' "Log measurement".
  void logMeasurement() => unawaited(measures.currentState?.log());

  void dispose() {
    segment.dispose();
    trends.dispose();
    for (final c in scrolls) {
      c.dispose();
    }
  }
}

/// Measures from a page of the Progress tab (Trends' Body weight card):
/// that tab's Measures, on body weight, so Back still goes to Home.
/// Anywhere else, its own screen ([openBodyScreen]).
void openMeasures(BuildContext context) {
  final tab = context.findAncestorStateOfType<_ProgressScreenState>();
  if (tab == null) {
    unawaited(openBodyScreen(context));
  } else {
    tab.widget.controller.showMeasures(MeasurementKind.weight);
  }
}

/// Measures' floating "Log measurement", on the shell while the Progress
/// tab shows Measures, as its own screen has it. Android only: iOS has the
/// same action as the "+" in the tab's header ([RoutinesFab]'s split).
class ProgressFab extends StatelessWidget {
  const ProgressFab({super.key, required this.controller});

  final ProgressTabController controller;

  /// Whether this platform shows it.
  static bool get shown => !AppPlatform.isIOS;

  @override
  Widget build(BuildContext context) => FloatingActionButton.extended(
        onPressed: controller.logMeasurement,
        icon: Icon(AppIcons.add),
        label: Text(tr('Log measurement')),
      );
}

/// The Progress tab: History | Trends | Measures under one header, as
/// Routines has Routines | Exercises under its own. The header and the
/// segmented control stay put; the pages are all built, one shown, so each
/// keeps its state and its list's place, and a switch rebuilds none of
/// them. The header's line is the workouts logged, on every page, and it
/// is as tall without buttons as with them, so the control under it never
/// moves from page to page; its buttons are the page's: History's "Log a
/// past workout" and "Recently deleted", Measures' photos and iOS's "+".
class ProgressScreen extends StatefulWidget {
  const ProgressScreen({super.key, required this.controller});

  /// Shared with the shell.
  final ProgressTabController controller;

  @override
  State<ProgressScreen> createState() => _ProgressScreenState();
}

class _ProgressScreenState extends State<ProgressScreen> {
  late final _pages = [
    const HistoryScreen(),
    TrendsScreen(controller: widget.controller.trends),
    BodyScreen.tab(key: widget.controller.measures),
  ];

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return ValueListenableBuilder(
      valueListenable: controller.segment,
      builder: (context, segment, _) => Column(
        children: [
          _Header(segment: segment, controller: controller),
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.sm),
            child: GlassSegmented<ProgressSegment>(
              values: ProgressSegment.values,
              selected: segment,
              labelOf: (s) => s.label,
              onChanged: controller.show,
            ),
          ),
          Expanded(
            child: IndexedStack(
              index: segment.index,
              children: [
                for (final s in ProgressSegment.values)
                  PrimaryScrollController(controller: controller.scrolls[s.index], child: _pages[s.index]),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.segment, required this.controller});

  final ProgressSegment segment;
  final ProgressTabController controller;

  @override
  Widget build(BuildContext context) {
    final history = context.watch<HistoryStore>();
    final photos = context.read<ProgressPhotoStore>();
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: GlassIconButton.minTarget + 2 * AppSpacing.md),
      child: ScreenHeader(
        title: tr('Progress'),
        subtitle: HistoryScreen.subtitleOf(history),
        actions: switch (segment) {
          ProgressSegment.history => HistoryScreen.actionsOf(context, history),
          ProgressSegment.trends => const [],
          ProgressSegment.measures => [
              // The photos beside the measurements, as on Measures' screen.
              if (photos.canSave || photos.length > 0)
                GlassIconButton(
                  icon: AppIcons.photos,
                  tooltip: tr('Progress photos'),
                  onPressed: () => Navigator.of(context).pushNamed(AppRoutes.progressPhotos),
                ),
              // The page's one "+" (Android's is the floating button).
              if (!ProgressFab.shown)
                GlassIconButton(
                  icon: AppIcons.add,
                  tooltip: tr('Log measurement'),
                  onPressed: controller.logMeasurement,
                ),
            ],
        },
      ),
    );
  }
}
