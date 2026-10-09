import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/program.dart';
import '../models/routine.dart';
import '../services/next_workout.dart';
import '../services/routine_sections.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/routine_sections_store.dart';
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
import '../widgets/program_sheets.dart';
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
/// manages the lifter's routines, in Hevy's collapsible sections (H15):
/// the program running, ended programs, the lifter's folders, then "My
/// routines". Exercises is the library, which used to hide behind an
/// unlabelled book icon. The header's ⋯ opens the starter plans (Hevy's
/// Explore › Programs).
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
                const _RoutinesMenu(),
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

/// The routines in sections (hevy-reference H15, [RoutineSection.group]):
/// a header per section that collapses it (the state is kept in
/// [RoutineSectionsStore]), and the section's cards in a
/// [SliverReorderableList] of their own, so a drag reorders within its
/// section: a program's days by `program_day` (Up next follows), the rest
/// by `routines.position`.
class _RoutineList extends StatelessWidget {
  const _RoutineList({required this.bottomPadding});

  final double bottomPadding;

  /// Moves the card at [from] to [to] within [section] and saves the order.
  Future<void> _reorder(BuildContext context, RoutineSection section, int from, int to) async {
    final store = context.read<RoutineStore>();
    final ids = [for (final r in section.routines) r.id];
    ids.insert(to, ids.removeAt(from));
    try {
      if (section.program case final program?) {
        await store.reorderProgram(program.id, ids);
      } else {
        // The section's routines take its slots in the whole list, in
        // their new order; every other routine keeps its place.
        final members = ids.toSet();
        var next = 0;
        await store.reorder([
          for (final r in store.routines) members.contains(r.id) ? ids[next++] : r.id,
        ]);
      }
    } catch (_) {
      if (context.mounted) showSnack(context, 'Couldn\'t save the new order.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<RoutineStore>();
    final routines = store.routines;
    final sectionsStore = context.read<RoutineSectionsStore>();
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
            Center(
              child: AdaptiveTextButton(
                label: 'Browse starter plans',
                onPressed: () => choosePlan(context),
              ),
            ),
            const _AddSharedRoutine(),
          ],
        );
      }
      return ValueListenableBuilder(
        valueListenable: sectionsStore.listenable(),
        builder: (context, _, _) {
          final sections = RoutineSection.group(routines, store.programs);
          SliverPadding sides(Widget sliver, {double top = 0, double bottom = 0}) => SliverPadding(
                padding: EdgeInsets.fromLTRB(side, top, side, bottom),
                sliver: sliver,
              );
          final slivers = <Widget>[];
          for (final (i, section) in sections.indexed) {
            final collapsed =
                sectionsStore.isCollapsed(section.key, byDefault: section.collapsedByDefault);
            slivers.add(sides(
              top: i == 0 ? AppSpacing.sm : 0,
              SliverToBoxAdapter(
                child: _SectionHeader(
                  section: section,
                  collapsed: collapsed,
                  onToggle: () => sectionsStore.setCollapsed(section.key, !collapsed,
                      byDefault: section.collapsedByDefault),
                ),
              ),
            ));
            if (collapsed) continue;
            slivers.add(sides(SliverReorderableList(
              itemCount: section.routines.length,
              onReorderItem: (from, to) => _reorder(context, section, from, to),
              proxyDecorator: (child, _, animation) => ScaleTransition(
                scale: Tween(begin: 1.0, end: 1.02).animate(animation),
                child: Material(type: MaterialType.transparency, child: child),
              ),
              itemBuilder: (context, k) {
                final r = section.routines[k];
                return Padding(
                  key: ValueKey(r.id),
                  padding: const EdgeInsets.only(bottom: AppSpacing.md),
                  // A handle on each card, and a long press anywhere on it.
                  child: ReorderableDelayedDragStartListener(
                    index: k,
                    child: _RoutineCard(routine: r, index: k, lastDone: lastDone[r.id]),
                  ),
                );
              },
            )));
          }
          return CustomScrollView(
            slivers: [
              ...slivers,
              sides(const SliverToBoxAdapter(child: _AddSharedRoutine()), bottom: bottomPadding),
            ],
          );
        },
      );
    });
  }
}

enum _SectionAction { details, end }

/// A section's header: "▾ Starter Full Body · 2", what the section is
/// (the plan running, when an ended one ended), and for a program its ⋯:
/// Program details, and End program while it runs. A tap on the title
/// collapses or opens the section.
class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.section, required this.collapsed, required this.onToggle});

  final RoutineSection section;
  final bool collapsed;
  final VoidCallback onToggle;

  String? get _subtitle {
    final program = section.program;
    if (program == null) return null;
    final ended = program.archivedAt;
    return ended == null ? 'Your plan · Up next follows it' : 'Ended ${DateFormat.MMMd().format(ended)}';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final program = section.program;
    final subtitle = _subtitle;
    final count = section.routines.length;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              button: true,
              expanded: !collapsed,
              label: '${section.title}, ${plural(count, 'routine')}'
                  '${subtitle == null ? '' : ', $subtitle'}',
              hint: collapsed ? 'Shows its routines' : 'Hides its routines',
              // The InkWell's own tap goes with its semantics below.
              onTap: onToggle,
              excludeSemantics: true,
              child: InkWell(
                onTap: onToggle,
                borderRadius: BorderRadius.circular(AppRadii.sm),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                    child: Row(
                      children: [
                        Icon(collapsed ? Icons.chevron_right_rounded : Icons.expand_more_rounded,
                            color: p.textSecondary),
                        const SizedBox(width: AppSpacing.xs),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(section.label,
                                  style: TextStyle(
                                      color: p.textPrimary,
                                      fontSize: 17,
                                      fontWeight: FontWeight.w700)),
                              if (subtitle != null)
                                Text(subtitle,
                                    style: TextStyle(color: p.textSecondary, fontSize: 13)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (program != null) _ProgramMenu(program: program),
        ],
      ),
    );
  }
}

/// A program section's ⋯: Program details, and End program while it runs.
class _ProgramMenu extends StatelessWidget {
  const _ProgramMenu({required this.program});

  final Program program;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return PopupMenuButton<_SectionAction>(
      tooltip: '${program.name} options',
      icon: Icon(AppIcons.more, color: p.textSecondary),
      color: Color.alphaBlend(p.glassFillStrong, p.base),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.sm),
        side: BorderSide(color: p.glassBorder),
      ),
      onSelected: (a) => switch (a) {
        _SectionAction.details => showProgramDetails(context, program),
        _SectionAction.end => confirmEndProgram(context, program),
      },
      itemBuilder: (_) => [
        const PopupMenuItem(value: _SectionAction.details, child: Text('Program details')),
        if (program.isActive)
          PopupMenuItem(
            value: _SectionAction.end,
            child: Text('End program', style: TextStyle(color: p.dangerText)),
          ),
      ],
    );
  }
}

enum _TabAction { plans, shared }

/// The Routines tab's ⋯: the starter plans (Hevy's Explore › Programs) and
/// adding a shared routine.
class _RoutinesMenu extends StatelessWidget {
  const _RoutinesMenu();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return PopupMenuButton<_TabAction>(
      tooltip: 'Routines menu',
      icon: Icon(AppIcons.more, color: p.textSecondary),
      color: Color.alphaBlend(p.glassFillStrong, p.base),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.sm),
        side: BorderSide(color: p.glassBorder),
      ),
      onSelected: (a) => switch (a) {
        _TabAction.plans => choosePlan(context),
        _TabAction.shared => showAddSharedRoutine(context),
      },
      itemBuilder: (_) => const [
        PopupMenuItem(value: _TabAction.plans, child: Text('Starter plans')),
        PopupMenuItem(value: _TabAction.shared, child: Text('Add a shared routine')),
      ],
    );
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
