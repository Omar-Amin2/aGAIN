import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/routine.dart';
import '../services/next_workout.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/routine_store.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/date_grouping.dart';
import '../utils/units.dart';
import '../widgets/adaptive.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/glass_nav_bar.dart';
import '../widgets/routine_share_sheets.dart';
import 'exercise_library_view.dart';
import 'routine_builder_screen.dart';
import 'workout_launcher.dart';

/// The Routines tab's two pages.
enum RoutinesSection {
  routines('Routines', 'New routine'),
  exercises('Exercises', 'New exercise');

  const RoutinesSection(this.label, this.newLabel);
  final String label;

  /// What the page's "+" makes.
  final String newLabel;
}

/// What the Routines tab shares with the shell: the page on show (the
/// shell's floating button follows it and the drawer sets it) and that
/// page's "New …" action.
class RoutinesTabController {
  final section = ValueNotifier(RoutinesSection.routines);

  /// The Exercises page, whose "New exercise" sheet starts from its search.
  final library = GlobalKey<ExerciseLibraryViewState>();

  void show(RoutinesSection s) => section.value = s;

  /// "New routine" opens the builder; "New exercise" the new-exercise sheet.
  void createNew(BuildContext context) {
    switch (section.value) {
      case RoutinesSection.routines:
        openRoutineBuilder(context);
      case RoutinesSection.exercises:
        library.currentState?.createCustom();
    }
  }

  void dispose() => section.dispose();
}

/// The floating "New routine" / "New exercise" button, on the shell while
/// the Routines tab shows. Android only: iOS has the same action as a "+"
/// in the tab's header. Hidden while the keyboard is up, so it can't cover
/// search results.
class RoutinesFab extends StatelessWidget {
  const RoutinesFab({super.key, required this.controller});

  final RoutinesTabController controller;

  /// Whether this platform shows it.
  static bool get shown => !AppPlatform.isIOS;

  /// Height plus margin: what a list leaves at its end to scroll clear.
  static const clearance = 56.0 + AppSpacing.lg;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.viewInsetsOf(context).bottom > 0) return const SizedBox.shrink();
    return ValueListenableBuilder(
      valueListenable: controller.section,
      builder: (context, section, _) => FloatingActionButton.extended(
        onPressed: () => controller.createNew(context),
        icon: Icon(AppIcons.add),
        label: Text(section.newLabel),
      ),
    );
  }
}

/// Screen 4: Routines | Exercises. Routines lists, starts, reorders and
/// manages the lifter's routines; Exercises is the library, which used to
/// hide behind an unlabelled book icon.
class RoutinesScreen extends StatefulWidget {
  const RoutinesScreen({super.key, this.controller});

  /// Shared with the shell; the screen makes its own when it has none.
  final RoutinesTabController? controller;

  @override
  State<RoutinesScreen> createState() => _RoutinesScreenState();
}

class _RoutinesScreenState extends State<RoutinesScreen> {
  RoutinesTabController? _own;

  RoutinesTabController get _controller => widget.controller ?? (_own ??= RoutinesTabController());

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final count = context.select<RoutineStore, int>((s) => s.routines.length);
    final listEnd =
        navClearance(context) + (RoutinesFab.shown ? RoutinesFab.clearance : AppSpacing.lg);
    return DefaultTabController(
      length: RoutinesSection.values.length,
      initialIndex: controller.section.value.index,
      child: _SectionSync(
        controller: controller,
        child: Column(
          children: [
            ScreenHeader(
              title: 'Routines',
              subtitle: count == 0 ? null : plural(count, 'saved routine'),
              actions: [
                if (!RoutinesFab.shown)
                  ValueListenableBuilder(
                    valueListenable: controller.section,
                    builder: (context, section, _) => GlassIconButton(
                      icon: AppIcons.add,
                      tooltip: section.newLabel,
                      onPressed: () => controller.createNew(context),
                    ),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
              child: TabBar(
                tabs: [
                  for (final s in RoutinesSection.values) Tab(text: s.label, height: 48),
                ],
              ),
            ),
            Expanded(
              child: TabBarView(
                children: [
                  _RoutineList(bottomPadding: listEnd),
                  ExerciseLibraryView(key: controller.library, bottomPadding: listEnd),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Keeps the [DefaultTabController] above it and the controller's section
/// in step, whichever of them changes.
class _SectionSync extends StatefulWidget {
  const _SectionSync({required this.controller, required this.child});

  final RoutinesTabController controller;
  final Widget child;

  @override
  State<_SectionSync> createState() => _SectionSyncState();
}

class _SectionSyncState extends State<_SectionSync> {
  TabController? _tabs;

  @override
  void initState() {
    super.initState();
    widget.controller.section.addListener(_fromSection);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tabs = DefaultTabController.of(context);
    if (tabs != _tabs) {
      _tabs?.removeListener(_fromTabs);
      _tabs = tabs..addListener(_fromTabs);
    }
  }

  @override
  void didUpdateWidget(_SectionSync old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.section.removeListener(_fromSection);
      widget.controller.section.addListener(_fromSection);
    }
  }

  @override
  void dispose() {
    widget.controller.section.removeListener(_fromSection);
    _tabs?.removeListener(_fromTabs);
    super.dispose();
  }

  void _fromTabs() {
    final section = RoutinesSection.values[_tabs!.index];
    if (widget.controller.section.value != section) widget.controller.section.value = section;
  }

  // Set from outside (the drawer): jump rather than slide.
  void _fromSection() {
    final i = widget.controller.section.value.index;
    if (_tabs != null && _tabs!.index != i) _tabs!.index = i;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _RoutineList extends StatelessWidget {
  const _RoutineList({required this.bottomPadding});

  final double bottomPadding;

  Future<void> _reorder(BuildContext context, List<String> ids) async {
    try {
      await context.read<RoutineStore>().reorder(ids);
    } catch (_) {
      if (context.mounted) showSnack(context, 'Couldn\'t save the new order.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final routines = context.watch<RoutineStore>().routines;
    final lastDone = NextWorkout.lastDoneByRoutine(context.watch<HistoryStore>().sessions);
    return LayoutBuilder(builder: (context, c) {
      // One column of cards, at most 720 wide; the margins still scroll.
      final side = math.max(AppSpacing.lg, (c.maxWidth - 720) / 2);
      if (routines.isEmpty) {
        return ListView(
          padding: EdgeInsets.fromLTRB(side, AppSpacing.md, side, bottomPadding),
          children: [
            EmptyState(
              icon: Icons.list_alt_rounded,
              title: 'No routines yet',
              message: 'A routine is a saved list of exercises with your target sets, '
                  'reps and weight. Create one to start logging.',
              actionLabel: 'Create your first routine',
              onAction: () => openRoutineBuilder(context),
            ),
            const SizedBox(height: AppSpacing.sm),
            const _AddSharedRoutine(),
          ],
        );
      }
      return ReorderableListView.builder(
        padding: EdgeInsets.fromLTRB(side, AppSpacing.md, side, bottomPadding),
        // A handle on each card, and a long press anywhere on it.
        buildDefaultDragHandles: false,
        itemCount: routines.length,
        footer: const _AddSharedRoutine(),
        onReorderItem: (from, to) {
          final ids = [for (final r in routines) r.id];
          ids.insert(to, ids.removeAt(from));
          _reorder(context, ids);
        },
        proxyDecorator: (child, _, animation) => ScaleTransition(
          scale: Tween(begin: 1.0, end: 1.02).animate(animation),
          child: Material(type: MaterialType.transparency, child: child),
        ),
        itemBuilder: (context, i) {
          final r = routines[i];
          return Padding(
            key: ValueKey(r.id),
            padding: const EdgeInsets.only(bottom: AppSpacing.md),
            child: ReorderableDelayedDragStartListener(
              index: i,
              child: _RoutineCard(routine: r, index: i, lastDone: lastDone[r.id]),
            ),
          );
        },
      );
    });
  }
}

/// "Add a shared routine" under the list (also in Settings › Data): a
/// routine someone sent as a message or a `.wtroutine` file.
class _AddSharedRoutine extends StatelessWidget {
  const _AddSharedRoutine();

  @override
  Widget build(BuildContext context) => Center(
        child: AdaptiveTextButton(
          label: 'Add a shared routine',
          onPressed: () => showAddSharedRoutine(context),
        ),
      );
}

enum _RoutineAction { edit, duplicate, share, delete }

/// A routine as Hevy lays it out: name, when it was last done, its
/// exercises, and a full-width Start. Tap to edit; drag to reorder; ⋯ for
/// Edit, Duplicate, Share and Delete.
class _RoutineCard extends StatelessWidget {
  const _RoutineCard({required this.routine, required this.index, required this.lastDone});

  final Routine routine;
  final int index;
  final DateTime? lastDone;

  Future<void> _delete(BuildContext context) async {
    final ok = await confirmDialog(
      context,
      title: 'Delete "${routine.name}"?',
      message: 'Past workouts stay in your history.',
    );
    if (ok && context.mounted) {
      await context.read<RoutineStore>().delete(routine.id);
    }
  }

  Future<void> _duplicate(BuildContext context) async {
    try {
      final copy = await context.read<RoutineStore>().duplicate(routine);
      if (context.mounted) showSnack(context, 'Saved "${copy.name}".');
    } catch (_) {
      if (context.mounted) showSnack(context, 'Couldn\'t duplicate "${routine.name}".');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final routineItems = context.watch<RoutineStore>().itemsFor(routine.id);
    final library = context.watch<LibraryStore>();
    final items = routineItems.length;
    final names = routineItems
        .map((i) => library.find(i.exerciseId)?.name)
        .whereType<String>()
        .join(', ');
    void edit() => openRoutineBuilder(context, routine: routine);
    const endInset = EdgeInsets.only(right: AppSpacing.cardInset - AppSpacing.xs);

    return GlassPanel(
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.cardInset, AppSpacing.xs, AppSpacing.xs, AppSpacing.cardInset),
      onTap: edit,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(routine.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text(
                        '${lastDoneLabel(lastDone)} · ${plural(items, 'exercise')}',
                        style: TextStyle(
                            color: p.accentText, fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ),
              // Screen readers move cards with the list's own actions.
              ExcludeSemantics(
                child: ReorderableDragStartListener(
                  index: index,
                  child: SizedBox.square(
                    dimension: 48,
                    child: Icon(Icons.drag_indicator_rounded, color: p.textTertiary),
                  ),
                ),
              ),
              PopupMenuButton<_RoutineAction>(
                tooltip: 'More',
                icon: Icon(AppIcons.more, color: p.textSecondary),
                color: Color.alphaBlend(p.glassFillStrong, p.base),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  side: BorderSide(color: p.glassBorder),
                ),
                onSelected: (a) => switch (a) {
                  _RoutineAction.edit => edit(),
                  _RoutineAction.duplicate => _duplicate(context),
                  _RoutineAction.share => shareRoutine(context, routine),
                  _RoutineAction.delete => _delete(context),
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: _RoutineAction.edit, child: Text('Edit')),
                  const PopupMenuItem(value: _RoutineAction.duplicate, child: Text('Duplicate')),
                  // A routine with no exercises has nothing to share.
                  if (items > 0)
                    const PopupMenuItem(value: _RoutineAction.share, child: Text('Share')),
                  PopupMenuItem(
                    value: _RoutineAction.delete,
                    child: Text('Delete', style: TextStyle(color: p.dangerText)),
                  ),
                ],
              ),
            ],
          ),
          if (names.isNotEmpty)
            Padding(
              padding: endInset,
              child: Text(names,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: p.textSecondary, fontSize: 13)),
            ),
          const SizedBox(height: AppSpacing.md),
          Padding(
            padding: endInset,
            // Tonal, not the red plate: a list of Starts would be a screen
            // of primary buttons.
            child: items == 0
                ? FilledButton.tonalIcon(
                    onPressed: edit,
                    icon: Icon(AppIcons.add),
                    label: const Text('Add exercises'),
                  )
                : FilledButton.tonalIcon(
                    onPressed: () => startWorkout(context, routine: routine),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: const Text('Start workout'),
                  ),
          ),
        ],
      ),
    );
  }
}
