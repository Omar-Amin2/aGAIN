import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/program.dart';
import '../models/routine.dart';
import '../services/next_workout.dart';
import '../services/routine_sections.dart';
import '../services/workout_estimate.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/routine_sections_store.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../state/sync_controller.dart';
import '../state/tips.dart';
import '../state/training_profile.dart';
import '../state/up_next_pick.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/date_grouping.dart';
import '../state/pro_controller.dart';
import '../widgets/adaptive.dart';
import '../widgets/plan_with_ai.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/glass_nav_bar.dart';
import '../widgets/pro_gate.dart' show ProBadge;
import '../widgets/program_sheets.dart';
import '../widgets/routine_actions.dart';
import '../widgets/routine_folder_sheets.dart';
import '../widgets/routine_share_sheets.dart';
import '../widgets/sync_widgets.dart';
import '../widgets/tab_section_sync.dart';
import '../widgets/tip_card.dart';
import '../widgets/training_max_raise_sheet.dart';
import 'exercise_library_view.dart';
import 'program_editor_screen.dart';
import 'recently_deleted_screen.dart';
import 'routine_builder_screen.dart';
import 'workout_launcher.dart';
import '../l10n/l10n.dart';

/// The Routines tab's two pages.
enum RoutinesSection {
  // "routine, program or folder" covers all six rows of Create: a starter
  // plan is a program, a shared routine or an AI's a routine.
  routines('Routines', 'Create', 'Create a routine, program or folder'),
  exercises('Exercises', 'New exercise', 'New exercise');

  const RoutinesSection(this._label, this._newLabel, this._newTooltip);
  final String _label;
  String get label => tr(_label);

  /// The page's "+" (the floating button's label).
  final String _newLabel;

  String get newLabel => tr(_newLabel);

  /// What it makes, for its tooltip and screen readers.
  final String _newTooltip;

  String get newTooltip => tr(_newTooltip);
}

enum _Create { routine, program, starterPlan, askAi, folder, shared }

/// The Routines page's one way to make anything (owner feedback, UX round
/// 2: "the 3 dots and the plus and the new program and new routine yellow
/// text buttons all do the same thing right? it makes me feel confused"):
/// the header's "+" on iOS, the floating Create on Android, both opening
/// this sheet. Each row says what it makes, so a program no longer reads
/// as a folder: Routine, Program, Starter plan, Plan with AI (owner, 12
/// Oct; was Ask your AI), Folder and Shared routine.
Future<void> showCreateMenu(BuildContext context) async {
  final pick = await showAdaptiveChooser<_Create>(
    context,
    title: tr('Create'),
    sheet: true,
    options: [
      ChooserOption(
        value: _Create.routine,
        label: tr('Routine'),
        detail: tr('Exercises and sets to start any time'),
        icon: AppIcons.newRoutine,
      ),
      ChooserOption(
        value: _Create.program,
        label: tr('Program'),
        detail: tr('Routines that take turns on Home, in order'),
        icon: AppIcons.program,
      ),
      ChooserOption(
        value: _Create.starterPlan,
        label: tr('Starter plan'),
        detail: tr('A ready-made program to begin with'),
        icon: AppIcons.starterPlan,
      ),
      ChooserOption(
        value: _Create.askAi,
        label: tr(kPlanWithAiLabel),
        detail: tr(kPlanWithAiDetail),
        icon: AppIcons.askAi,
      ),
      ChooserOption(
        value: _Create.folder,
        label: tr('Folder'),
        detail: tr('Only groups routines'),
        icon: AppIcons.newFolder,
      ),
      ChooserOption(
        value: _Create.shared,
        label: tr('Shared routine'),
        detail: tr('One someone sent you'),
        icon: AppIcons.sharedRoutine,
      ),
    ],
  );
  if (pick == null || !context.mounted) return;
  switch (pick) {
    case _Create.routine:
      await openRoutineBuilder(context);
    case _Create.program:
      await openProgramEditor(context);
    case _Create.starterPlan:
      await choosePlan(context);
    case _Create.askAi:
      await showPlanWithAi(context);
    case _Create.folder:
      await showNewFolderSheet(context);
    case _Create.shared:
      await showAddSharedRoutine(context);
  }
}

/// What the Routines tab shares with the shell: the page on show (the
/// shell's floating button follows it and the drawer sets it) and that
/// page's "New …" action.
class RoutinesTabController {
  final section = ValueNotifier(RoutinesSection.routines);

  /// The Exercises page, whose "New exercise" sheet starts from its search.
  final library = GlobalKey<ExerciseLibraryViewState>();

  void show(RoutinesSection s) => section.value = s;

  /// "Create" asks what to make ([showCreateMenu]); "New exercise" opens
  /// the new-exercise sheet.
  void createNew(BuildContext context) {
    switch (section.value) {
      case RoutinesSection.routines:
        showCreateMenu(context);
      case RoutinesSection.exercises:
        library.currentState?.createCustom();
    }
  }

  void dispose() => section.dispose();
}

/// The floating "Create" / "New exercise" button, on the shell while the
/// Routines tab shows. Android only: iOS has the same action as the one
/// "+" in the tab's header. Hidden while the keyboard is up, so it can't
/// cover search results.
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
        tooltip: section.newTooltip,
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
/// unlabelled book icon. Each page has one way to make something (owner
/// feedback, UX round 2): the header's "+" on iOS, the floating button on
/// Android; on Routines it is Create ([showCreateMenu]), which holds the
/// new folder, the starter plans (Hevy's Explore › Programs) and a shared
/// routine too.
class RoutinesScreen extends StatefulWidget {
  const RoutinesScreen({super.key, this.controller});

  /// Shared with the shell; the screen makes its own when it has none.
  final RoutinesTabController? controller;

  /// The Routines page's list (for tests).
  static const listKey = ValueKey('routines-list');

  /// The Programs and Routines headings (for tests).
  static const programsHeadingKey = ValueKey('routines-programs-heading');
  static const routinesHeadingKey = ValueKey('routines-routines-heading');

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
    final deleted = context.select<RoutineStore, bool>((s) => s.recentlyDeleted.isNotEmpty);
    final listEnd =
        navClearance(context) + (RoutinesFab.shown ? RoutinesFab.clearance : AppSpacing.lg);
    return DefaultTabController(
      length: RoutinesSection.values.length,
      initialIndex: controller.section.value.index,
      child: TabSectionSync(
        section: controller.section,
        values: RoutinesSection.values,
        child: Column(
          children: [
            ValueListenableBuilder(
              valueListenable: controller.section,
              builder: (context, section, _) => ScreenHeader(
                title: tr('Routines'),
                subtitle: count == 0 ? null : plural(count, 'saved routine'),
                actions: [
                  // Routines deleted in the last 30 days (F193), as History
                  // shows its workouts'.
                  if (deleted && section == RoutinesSection.routines)
                    GlassIconButton(
                      icon: Icons.restore_from_trash_outlined,
                      tooltip: tr('Recently deleted'),
                      onPressed: () => openRecentlyDeleted(context),
                    ),
                  // The page's one "+" (Android's is the floating button).
                  if (!RoutinesFab.shown)
                    GlassIconButton(
                      icon: AppIcons.add,
                      tooltip: section.newTooltip,
                      onPressed: () => controller.createNew(context),
                    ),
                ],
              ),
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
              // The tab labels change pages, not a swipe: a swipe on this
              // page belongs to the card's Delete, and a page swipe that
              // started on a card deleted the routine instead of paging.
              child: TabBarView(
                physics: const NeverScrollableScrollPhysics(),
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

/// The routines in sections (hevy-reference H15, [RoutineSection.group]):
/// a header per section that collapses it (the state is kept in
/// [RoutineSectionsStore]), and the section's cards in a
/// [SliverReorderableList] of their own, so a drag reorders within its
/// section: a program's days by `program_day` (Up next follows), the rest
/// by `routines.position`.
///
/// Hevy's long-press drag between folders (§3.1, P7), and between
/// programs (owner request, 1.0.1): a routine dragged over another folder,
/// "My routines" or another program (its header, its cards, an empty
/// section's tile) lights up that section's header, and let go there it is
/// filed in it, or becomes the program's day, before the card under the
/// finger (else at the end); a program's day filed in a folder leaves its
/// program. Each section is a [SliverMainAxisGroup], whose painted extent
/// says where the finger is. Only the finger holding the card counts (a
/// second finger's tap changes nothing), and where it is when it lets go,
/// as the list scrolls under a finger held at its edge. The one day a
/// running program has left only reorders ([RoutineStore.canMove]).
/// Screen readers move a routine with its ⋯ › Move to….
class _RoutineList extends StatefulWidget {
  const _RoutineList({required this.bottomPadding});

  final double bottomPadding;

  @override
  State<_RoutineList> createState() => _RoutineListState();
}

/// A card being dragged: the section it came from and its routine.
typedef _Dragging = ({RoutineSection section, Routine routine});

class _RoutineListState extends State<_RoutineList> {
  final _lists = <String, GlobalKey<SliverReorderableListState>>{};
  final _groups = <String, GlobalKey>{};

  /// The cards on screen, by routine id: where a drop lands among them.
  final _cards = <String, BuildContext>{};

  List<RoutineSection> _sections = const [];
  _Dragging? _drag;

  /// The section under the finger that a drop would file [_drag] in.
  String? _target;

  /// Where each pointer down on the list went down, in the order they did:
  /// which of them holds the card a drag starts with.
  final _downs = <int, Offset>{};

  /// The pointer dragging [_drag]. Another finger's touches (a tap with a
  /// second finger) neither end the drag nor drop it.
  int? _pointer;

  /// Where [_pointer] last was. The list scrolls under a finger held at its
  /// edge, so the section under it changes with no move.
  Offset? _at;
  bool _retargetQueued = false;

  /// The name of the section [_target] is: what the dragged card says it
  /// moves to. A notifier, as the card is the list's own overlay, rebuilt
  /// on a move of the finger but not when the list scrolls under it.
  final _targetTitle = ValueNotifier<String?>(null);

  /// Home's "Change" pick, which moves the card marked Up next: Home is
  /// built beside this tab, so a pick there doesn't rebuild it otherwise.
  UpNextPickStore? _picks;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final picks = context.read<SettingsController>().upNextPick;
    if (picks != _picks) {
      _picks?.removeListener(_picked);
      _picks = picks..addListener(_picked);
    }
  }

  void _picked() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _picks?.removeListener(_picked);
    _targetTitle.dispose();
    super.dispose();
  }

  /// Brings [copy] into view in "My routines", where a program day's copy
  /// goes (after every program and folder), opened if it was collapsed.
  /// Cards are built as they scroll in: the section first, then the card.
  Future<void> _reveal(Routine copy) async {
    final sections = context.read<RoutineSectionsStore>();
    final duration = MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 250);
    if (sections.isCollapsed(RoutineSection.mineKey)) await sections.setCollapsed(RoutineSection.mineKey, false);
    await WidgetsBinding.instance.endOfFrame;
    final group = _groups[RoutineSection.mineKey]?.currentContext;
    if (!mounted || group == null || !group.mounted) return;
    await Scrollable.ensureVisible(group, duration: duration);
    await WidgetsBinding.instance.endOfFrame;
    final card = _cards[copy.id];
    if (mounted && card != null && card.mounted) {
      await Scrollable.ensureVisible(card, alignment: 0.5, duration: duration);
    }
  }

  void _setTarget(String? key) {
    if (key != _target && mounted) setState(() => _target = key);
    _targetTitle.value = _sections.where((s) => s.key == key).firstOrNull?.title;
  }

  /// Moves the card at [from] to [to] within [section] and saves the order.
  Future<void> _reorder(RoutineSection section, int from, int to) async {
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
      if (mounted) showSnack(context, tr('Couldn\'t save the order. Try again.'));
    }
  }

  void _startDrag(RoutineSection section, int index) {
    if (index >= section.routines.length) return;
    final routine = section.routines[index];
    // The one day a running program has left stays: its drag only
    // reorders.
    if (!context.read<RoutineStore>().canMove(routine)) return;
    _drag = (section: section, routine: routine);
    _pointer = _pointerOn(routine.id);
    _at = _pointer == null ? null : _downs[_pointer];
  }

  /// The pointer holding [id]'s card: the one down on it, else the one down
  /// longest (a long press starts the drag).
  int? _pointerOn(String id) {
    final box = _cards[id]?.findRenderObject();
    if (box is RenderBox && box.attached && box.hasSize) {
      final card = box.localToGlobal(Offset.zero) & box.size;
      for (final MapEntry(:key, :value) in _downs.entries) {
        if (card.contains(value)) return key;
      }
    }
    return _downs.keys.firstOrNull;
  }

  void _endDrag() {
    _pointer = null;
    _at = null;
    _drag = null;
    _setTarget(null);
  }

  /// The section a drop at [global] would move [_drag] to: another folder,
  /// "My routines" or another program, never its own section.
  RoutineSection? _dropTarget(Offset global) {
    final drag = _drag;
    final over = _sectionAt(global);
    if (drag == null || over == null || over.key == drag.section.key) return null;
    return over;
  }

  /// Lights up the section under the dragging finger.
  void _retarget() {
    final at = _at;
    _setTarget(at == null ? null : _dropTarget(at)?.key);
  }

  /// [list] with pull to refresh while backup is on ([sync] not null).
  static Widget _refreshable(SyncController? sync, Widget list) =>
      sync == null ? list : RefreshIndicator.adaptive(onRefresh: sync.syncNow, child: list);

  /// The list scrolled: once it is laid out again, the finger may be over
  /// another section.
  bool _onScroll(ScrollUpdateNotification n) {
    if (_drag != null && !_retargetQueued) {
      _retargetQueued = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _retargetQueued = false;
        if (mounted) _retarget();
      });
    }
    return false;
  }

  /// The section whose painted part holds [global], if any.
  RoutineSection? _sectionAt(Offset global) {
    for (final s in _sections) {
      final sliver = _groups[s.key]?.currentContext?.findRenderObject();
      if (sliver is! RenderSliver || !sliver.attached) continue;
      final extent = sliver.geometry?.paintExtent ?? 0;
      if (extent <= 0) continue;
      final toLocal = Matrix4.tryInvert(sliver.getTransformTo(null));
      if (toLocal == null) continue;
      final y = MatrixUtils.transformPoint(toLocal, global).dy;
      if (y >= 0 && y < extent) return s;
    }
    return null;
  }

  void _onDown(PointerDownEvent e) => _downs[e.pointer] = e.position;

  void _onMove(PointerMoveEvent e) {
    if (_drag == null || e.pointer != _pointer) return;
    _at = e.position;
    _retarget();
  }

  /// The dragging finger let go: over another section (where it is now,
  /// whatever lit up last), the routine is filed there, or joins that
  /// program as a day, instead of the list's own drop (cancelled before
  /// the list sees the pointer up).
  void _onUp(PointerUpEvent e) {
    _downs.remove(e.pointer);
    final drag = _drag;
    if (drag == null || e.pointer != _pointer) return;
    final section = _dropTarget(e.position);
    _endDrag();
    if (section == null) return;
    _lists[drag.section.key]?.currentState?.cancelReorder();
    final before = _dropBefore(section, e.position);
    unawaited(switch (section.program) {
      final program? => moveRoutineToProgram(context, drag.routine, program, before: before),
      null => moveRoutines(context, [drag.routine], section.folder, before: before),
    });
  }

  void _onCancel(PointerCancelEvent e) {
    _downs.remove(e.pointer);
    if (e.pointer == _pointer) _endDrag();
  }

  /// The first card of [section] whose middle is below [global]: a drop
  /// goes before it. Null (the end) when there is none on screen below it.
  String? _dropBefore(RoutineSection section, Offset global) {
    for (final r in section.routines) {
      final box = _cards[r.id]?.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final top = box.localToGlobal(Offset.zero).dy;
      if (global.dy < top + box.size.height / 2) return r.id;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<RoutineStore>();
    final routines = store.routines;
    final sectionsStore = context.read<RoutineSectionsStore>();
    final history = context.watch<HistoryStore>();
    // Pull to refresh fetches what another device wrote (an AI app, another
    // phone) at once; it also arrives on its own while the app is open.
    final sync = context.select<SyncController?, SyncController?>(
      (s) => s != null && s.account.backupEnabled ? s : null,
    );
    final lastDone = NextWorkout.lastDoneByRoutine(history.sessions);
    // The card Home's Up next offers, the program's next day or the
    // lifter's own rotation (Home clears a pick that no longer holds).
    final withExercises = {
      for (final r in routines)
        if (store.itemsFor(r.id).isNotEmpty) r.id,
    };
    final offered = offeredNext(store, history, withExercises, pick: _picks?.read());
    final upNext = offered == null || offered.needsExercises ? null : offered.routine.id;
    final bottomPadding = widget.bottomPadding;
    return LayoutBuilder(builder: (context, c) {
      // One column of cards, at most 720 wide; the margins still scroll.
      final side = math.max(AppSpacing.lg, (c.maxWidth - 720) / 2);
      return ValueListenableBuilder(
        valueListenable: sectionsStore.listenable(),
        builder: (context, _, _) {
          final kept = sectionsStore.keptFolders;
          final sections = RoutineSection.group(routines, store.programs,
              folders: kept, folderOrder: sectionsStore.folderOrder);
          _sections = sections;
          SliverPadding sides(Widget sliver, {double top = 0, double bottom = 0}) => SliverPadding(
                padding: EdgeInsets.fromLTRB(side, top, side, bottom),
                sliver: sliver,
              );
          final folders = sections.where((s) => s.kind == RoutineSectionKind.folder).length;
          Widget sectionSliver(RoutineSection section) {
            final collapsed =
                sectionsStore.isCollapsed(section.key, byDefault: section.collapsedByDefault);
            final header = SliverToBoxAdapter(
              child: _SectionHeader(
                section: section,
                collapsed: collapsed,
                dropTarget: _target == section.key,
                folders: folders,
                onToggle: () => sectionsStore.setCollapsed(section.key, !collapsed,
                    byDefault: section.collapsedByDefault),
              ),
            );
            final Widget? body = collapsed
                ? null
                : section.isEmpty
                    ? SliverToBoxAdapter(child: _EmptySectionTile(section: section))
                    : SliverReorderableList(
                        key: _lists.putIfAbsent(section.key, GlobalKey.new),
                        itemCount: section.routines.length,
                        onReorderStart: (k) => _startDrag(section, k),
                        onReorderEnd: (_) => _endDrag(),
                        onReorderItem: (from, to) => _reorder(section, from, to),
                        // The card says where it goes: the finger, and the
                        // card, sit on the header that lights up.
                        proxyDecorator: (child, _, animation) => ScaleTransition(
                          scale: Tween(begin: 1.0, end: 1.02).animate(animation),
                          child: Material(
                            type: MaterialType.transparency,
                            child: ValueListenableBuilder(
                              valueListenable: _targetTitle,
                              builder: (context, into, _) => _DropBadge(into: into, child: child),
                            ),
                          ),
                        ),
                        itemBuilder: (context, k) {
                          final r = section.routines[k];
                          return Padding(
                            key: ValueKey(r.id),
                            padding: const EdgeInsets.only(bottom: AppSpacing.md),
                            // A handle on each card, and a long press anywhere on it.
                            child: ReorderableDelayedDragStartListener(
                              index: k,
                              child: _CardSlot(
                                id: r.id,
                                slots: _cards,
                                // Swipe left to delete, with Undo (the ⋯
                                // has Delete for screen readers).
                                child: Dismissible(
                                  key: ValueKey('swipe-${r.id}'),
                                  direction: DismissDirection.endToStart,
                                  background: const _SwipeToDelete(),
                                  onDismissed: (_) => deleteRoutineWithUndo(context, r),
                                  child: _RoutineCard(
                                      routine: r,
                                      index: k,
                                      lastDone: lastDone[r.id],
                                      upNext: r.id == upNext,
                                      onCopied: _reveal),
                                ),
                              ),
                            ),
                          );
                        },
                      );
            final program = section.program;
            return sides(
              SliverMainAxisGroup(
                key: _groups.putIfAbsent(section.key, GlobalKey.new),
                slivers: [
                  header,
                  if (program != null && !collapsed)
                    SliverToBoxAdapter(child: CycleDoneCard(program: program, upNext: offered?.routine)),
                  ?body,
                ],
              ),
            );
          }

          // Programs and the lifter's routines apart, each under its
          // heading (owner feedback, UX round 1: a program rotates on Home,
          // a folder only groups). A group with nothing in it says what
          // goes there with its one button, and comes after a group with
          // something (UX round 2), so a lifter who never makes a program
          // sees their routines first; with neither, Routines leads.
          final programSections = [
            for (final s in sections)
              if (s.kind == RoutineSectionKind.program) s,
          ];
          final ownSections = [
            for (final s in sections)
              if (s.kind != RoutineSectionKind.program) s,
          ];
          List<Widget> group({required bool programs, required bool first}) {
            final members = programs ? programSections : ownSections;
            return [
              sides(
                top: first ? AppSpacing.sm : 0,
                SliverToBoxAdapter(
                  child: _GroupHeading(
                    key: programs ? RoutinesScreen.programsHeadingKey : RoutinesScreen.routinesHeadingKey,
                    programs: programs,
                    empty: members.isEmpty,
                    // Under the Routines tab, a "Routines" heading on top
                    // said it a third time (owner, 22 Oct); it stays to
                    // part them from programs above.
                    titled: programs || !first,
                  ),
                ),
              ),
              for (final section in members) sectionSliver(section),
            ];
          }

          final programsFirst = programSections.isNotEmpty;
          final slivers = [
            // What joining an account left here twice, offered for removal
            // until done or kept (sync's DuplicatesPanel).
            sides(const SliverToBoxAdapter(child: DuplicatesPanel(padding: EdgeInsets.only(top: AppSpacing.sm)))),
            // A routine the builder lost to the app being closed (F69).
            sides(const SliverToBoxAdapter(child: UnsavedRoutineCard(padding: EdgeInsets.only(top: AppSpacing.sm)))),
            // And a program the editor lost so.
            sides(const SliverToBoxAdapter(child: UnsavedProgramCard(padding: EdgeInsets.only(top: AppSpacing.sm)))),
            // A first-time tip (owner, 11 Oct), once there is a routine to
            // try it on.
            if (routines.isNotEmpty)
              sides(
                top: AppSpacing.sm,
                const SliverToBoxAdapter(child: TipSlot(candidates: [Tip.routineMenu])),
              ),
            ...group(programs: programsFirst, first: true),
            ...group(programs: !programsFirst, first: false),
          ];
          return Listener(
            onPointerDown: _onDown,
            onPointerMove: _onMove,
            onPointerUp: _onUp,
            onPointerCancel: _onCancel,
            child: NotificationListener<ScrollUpdateNotification>(
              onNotification: _onScroll,
              child: _refreshable(
                sync,
                CustomScrollView(
                  key: RoutinesScreen.listKey,
                  slivers: [
                    ...slivers,
                    SliverToBoxAdapter(child: SizedBox(height: bottomPadding)),
                  ],
                ),
              ),
            ),
          );
        },
      );
    });
  }
}

/// A heading over a group of sections (owner feedback, UX round 1): the
/// programs, each a rotation Up next follows, or the lifter's routines in
/// folders and "My routines". No button of its own (UX round 2: the page's
/// "+" makes everything); a group with nothing in it says what goes there
/// and carries its one way in ([_EmptyGroup]), gone once it has something.
class _GroupHeading extends StatelessWidget {
  const _GroupHeading({super.key, required this.programs, required this.empty, this.titled = true});

  final bool programs;
  final bool empty;

  /// Shows its title; without, only the empty group's panel, if any.
  final bool titled;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (titled)
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 40),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Semantics(
                  header: true,
                  child: Text(programs ? tr('Programs') : tr('Routines'),
                      style: TextStyle(color: p.textSecondary, fontSize: 15, fontWeight: FontWeight.w700)),
                ),
              ),
            ),
          if (empty) _EmptyGroup(programs: programs),
        ],
      ),
    );
  }
}

/// An empty group: one line on what goes there, and its button (for
/// programs two: make one, or start a ready-made one). Each label says what
/// it makes, and wraps at large text rather than being cut.
class _EmptyGroup extends StatelessWidget {
  const _EmptyGroup({required this.programs});

  final bool programs;

  /// The empty routines group's line (for tests).
  static const routinesLine = 'None yet. A routine is one workout you can start any time.';

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget button(String label, IconData icon, VoidCallback onPressed) => OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
          ),
          onPressed: onPressed,
          icon: Icon(icon),
          label: Text(label, textAlign: TextAlign.center),
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: GlassPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Programs: its two ways in, under the heading, with no line
            // (owner, 22 Oct: Routines felt dense). Stacked: side by side
            // they wrapped on a phone.
            if (programs) ...[
              button(tr(kCreateProgramLabel), AppIcons.program, () => openProgramEditor(context)),
              const SizedBox(height: AppSpacing.sm),
              button(tr(kBrowseStarterPlansLabel), AppIcons.starterPlan, () => choosePlan(context)),
            ] else ...[
              Text(tr(routinesLine), style: TextStyle(color: p.textSecondary)),
              const SizedBox(height: AppSpacing.md),
              button(tr(kCreateRoutineLabel), AppIcons.add, () => openRoutineBuilder(context)),
            ],
          ],
        ),
      ),
    );
  }
}

/// Behind a card swiped left: Delete, white on red in every palette.
class _SwipeToDelete extends StatelessWidget {
  const _SwipeToDelete();

  /// The plate red, darkened so white text on it is 5.5:1.
  static const _red = Color(0xFFC62D32);

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: _red,
        borderRadius: BorderRadius.circular(AppRadii.lg),
      ),
      child: Align(
        alignment: AlignmentDirectional.centerEnd,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(AppIcons.delete, color: Colors.white),
              const SizedBox(width: AppSpacing.sm),
              Text(tr('Delete'),
                  style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
            ],
          ),
        ),
      ),
    );
  }
}

/// The dragged card while it is over another folder or "My routines"
/// ([into]): an outline and "Move to Summer".
class _DropBadge extends StatelessWidget {
  const _DropBadge({required this.into, required this.child});

  final String? into;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final into = this.into;
    if (into == null) return child;
    final p = context.palette;
    return Stack(
      children: [
        child,
        // Over the card, not the gap the item keeps below it.
        Positioned.fill(
          bottom: AppSpacing.md,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppRadii.lg),
                border: Border.all(color: p.selectionEdge, width: 2),
              ),
              child: Center(
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
                  decoration: BoxDecoration(
                    color: p.primary,
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.drive_file_move_outline, color: p.onPrimary, size: 20),
                      const SizedBox(width: AppSpacing.sm),
                      Flexible(
                        child: Text(tr('Move to {0}', [into]),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: p.onPrimary, fontWeight: FontWeight.w700)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Keeps its context in [slots] under [id] while mounted: where a card is
/// on screen, for a drop between cards.
class _CardSlot extends StatefulWidget {
  const _CardSlot({required this.id, required this.slots, required this.child});

  final String id;
  final Map<String, BuildContext> slots;
  final Widget child;

  @override
  State<_CardSlot> createState() => _CardSlotState();
}

class _CardSlotState extends State<_CardSlot> {
  @override
  void initState() {
    super.initState();
    widget.slots[widget.id] = context;
  }

  @override
  void didUpdateWidget(_CardSlot old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id && identical(old.slots[old.id], context)) old.slots.remove(old.id);
    widget.slots[widget.id] = context;
  }

  @override
  void dispose() {
    if (identical(widget.slots[widget.id], context)) widget.slots.remove(widget.id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// An empty folder's, or an empty "My routines"', "+ Add a routine" (Hevy's
/// dashed "Add new routine" tile): a new routine made in it, or routines
/// moved in. A routine dragged onto it is filed there too.
class _EmptySectionTile extends StatelessWidget {
  const _EmptySectionTile({required this.section});

  final RoutineSection section;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    void add() => showAddToFolderSheet(context, section.folder);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Semantics(
        button: true,
        label: tr('Add a routine to {0}', [section.title]),
        excludeSemantics: true,
        onTap: add,
        child: CustomPaint(
          painter: _DashedBorder(color: p.textTertiary, radius: AppRadii.md),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadii.md),
              onTap: add,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 64),
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(AppIcons.add, color: p.textSecondary),
                      const SizedBox(width: AppSpacing.sm),
                      Flexible(
                        child: Text(tr('Add a routine'),
                            style: TextStyle(
                                color: p.textSecondary, fontWeight: FontWeight.w600)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A dashed rounded rectangle around its child.
class _DashedBorder extends CustomPainter {
  const _DashedBorder({required this.color, required this.radius});

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final outline = Path()
      ..addRRect(RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(0.75), Radius.circular(radius)));
    const dash = 6.0, gap = 4.0;
    for (final metric in outline.computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += dash + gap) {
        canvas.drawPath(metric.extractPath(d, math.min(d + dash, metric.length)), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorder old) => old.color != color || old.radius != radius;
}

enum _SectionAction { details, share, maxes, raise, rename, edit, end, again, delete }

/// A section's header: "▾ Starter Full Body · 2", what the section is
/// (the plan running, when an ended one ended), and its ⋯: for a program,
/// Program details, Share, Rename, Edit days, End program while it runs (Start
/// again once ended) and Delete program; for a folder, Share, Reorder
/// folders, Rename, Add a routine and Delete. A tap on the title collapses or
/// opens the section. While a dragged routine would be filed here, it
/// lights up.
class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.section,
    required this.collapsed,
    required this.onToggle,
    this.dropTarget = false,
    this.folders = 0,
  });

  final RoutineSection section;
  final bool collapsed;
  final VoidCallback onToggle;
  final bool dropTarget;

  /// How many folders the tab shows (a folder's ⋯ offers Reorder folders
  /// with two or more).
  final int folders;

  String? get _subtitle {
    if (dropTarget) return tr('Let go to move it here');
    final program = section.program;
    if (program == null) return null;
    final ended = program.archivedAt;
    final days = program.daysPerWeek;
    return [
      ended == null ? tr('Your plan · Up next follows it') : tr('Ended {0}', [DateFormat.MMMd().format(ended)]),
      // Kept on one line when the subtitle wraps.
      if (days != null) tr('{0} a week', [plural(days, 'day')]).replaceAll(' ', '\u00A0'),
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final store = context.read<RoutineStore>();
    final program = section.program;
    final subtitle = _subtitle;
    final count = section.routines.length;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      decoration: BoxDecoration(
        color: dropTarget ? p.glassFillStrong : Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadii.sm),
        border: Border.all(color: dropTarget ? p.accentText : Colors.transparent, width: 1.5),
      ),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              button: true,
              expanded: !collapsed,
              label: '${section.title}, ${plural(count, 'routine')}'
                  '${subtitle == null ? '' : ', $subtitle'}',
              hint: collapsed ? tr('Shows its routines') : tr('Hides its routines'),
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
                                    style: TextStyle(
                                        color: dropTarget ? p.accentText : p.textSecondary,
                                        fontSize: 13,
                                        fontWeight: dropTarget ? FontWeight.w600 : null)),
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
          if (program != null)
            _ProgramMenu(
              program: program,
              shareable: section.routines.any((r) => store.itemsFor(r.id).isNotEmpty),
            ),
          if (section.kind == RoutineSectionKind.folder)
            _FolderMenu(
              folder: section.title,
              shareable: section.routines.any((r) => store.itemsFor(r.id).isNotEmpty),
              folders: folders,
            ),
        ],
      ),
    );
  }
}

enum _FolderAction { share, reorder, rename, add, delete }

/// A folder section's ⋯ (Hevy's folder ⋯): Share (its routines with
/// exercises), Reorder folders (with another folder to order it among),
/// Rename, Add a routine, Delete (its routines move to "My routines").
class _FolderMenu extends StatelessWidget {
  const _FolderMenu({required this.folder, required this.shareable, required this.folders});

  final String folder;

  /// Whether a routine in it has exercises to share.
  final bool shareable;

  /// How many folders there are.
  final int folders;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return PopupMenuButton<_FolderAction>(
      tooltip: tr('{0} options', [folder]),
      icon: Icon(AppIcons.more, color: p.textSecondary),
      color: Color.alphaBlend(p.glassFillStrong, p.base),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.sm),
        side: BorderSide(color: p.glassBorder),
      ),
      onSelected: (a) => switch (a) {
        _FolderAction.share => shareFolder(context, folder),
        _FolderAction.reorder => showReorderFoldersSheet(context),
        _FolderAction.rename => showRenameFolderSheet(context, folder),
        _FolderAction.add => showAddToFolderSheet(context, folder),
        _FolderAction.delete => deleteFolderWithUndo(context, folder),
      },
      itemBuilder: (_) => [
        if (shareable) PopupMenuItem(value: _FolderAction.share, child: Text(tr('Share'))),
        if (folders > 1)
          PopupMenuItem(value: _FolderAction.reorder, child: Text(tr('Reorder folders'))),
        PopupMenuItem(value: _FolderAction.rename, child: Text(tr('Rename'))),
        // As the empty folder's own button says it.
        PopupMenuItem(value: _FolderAction.add, child: Text(tr('Add a routine'))),
        PopupMenuItem(
          value: _FolderAction.delete,
          child: Text(tr('Delete folder'), style: TextStyle(color: p.dangerText)),
        ),
      ],
    );
  }
}

/// A program section's ⋯ (owner feedback, UX round 1): Program details,
/// Rename, Edit days (the program editor), End program while it runs or
/// Start again once ended, and Delete program (a starter program installed
/// or one of the lifter's own), which asks whether its routines stay.
class _ProgramMenu extends StatelessWidget {
  const _ProgramMenu({required this.program, required this.shareable});

  final Program program;

  /// Whether a day of it has exercises to share.
  final bool shareable;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final raisable = program.isActive &&
        context.select<ProController, bool>((c) => c.salesOpen) &&
        usesTrainingMax(context, program, listen: true);
    // Setting the maxes by hand is free, all in one sheet (F253; decisions.md
    // p8d): Pro has its raise for that.
    final byHand =
        !context.select<ProController, bool>((c) => c.isPro) && usesTrainingMax(context, program, listen: true);
    return PopupMenuButton<_SectionAction>(
      tooltip: tr('{0} options', [program.name]),
      icon: Icon(AppIcons.more, color: p.textSecondary),
      color: Color.alphaBlend(p.glassFillStrong, p.base),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.sm),
        side: BorderSide(color: p.glassBorder),
      ),
      onSelected: (a) => switch (a) {
        _SectionAction.details => showProgramDetails(context, program),
        _SectionAction.share => shareProgram(context, program),
        _SectionAction.maxes => editTrainingMaxes(context, program),
        _SectionAction.raise => openTrainingMaxRaise(context, program),
        _SectionAction.rename => renameProgram(context, program),
        _SectionAction.edit => openProgramEditor(context, program: program),
        _SectionAction.end => confirmEndProgram(context, program),
        _SectionAction.again => startProgramAgain(context, program),
        _SectionAction.delete => confirmDeleteProgram(context, program),
      },
      itemBuilder: (_) => [
        PopupMenuItem(value: _SectionAction.details, child: Text(tr('Program details'))),
        if (shareable) PopupMenuItem(value: _SectionAction.share, child: Text(tr('Share'))),
        if (byHand) PopupMenuItem(value: _SectionAction.maxes, child: Text(tr('Training maxes'))),
        // Pro's periodized blocks, once Pro is on sale; Pro opens without it.
        // Beside the free one above it, it says it is Pro's.
        if (raisable)
          PopupMenuItem(
            value: _SectionAction.raise,
            child: byHand
                ? Row(children: [
                    Flexible(child: Text(tr('Raise training maxes'))),
                    const SizedBox(width: AppSpacing.sm),
                    const ProBadge(),
                  ])
                : Text(tr('Raise training maxes')),
          ),
        PopupMenuItem(value: _SectionAction.rename, child: Text(tr('Rename'))),
        PopupMenuItem(value: _SectionAction.edit, child: Text(tr('Edit days'))),
        if (program.isActive)
          PopupMenuItem(
            value: _SectionAction.end,
            child: Text(tr('End program'), style: TextStyle(color: p.dangerText)),
          )
        else
          PopupMenuItem(value: _SectionAction.again, child: Text(tr('Start again'))),
        PopupMenuItem(
          value: _SectionAction.delete,
          child: Text(tr('Delete program'), style: TextStyle(color: p.dangerText)),
        ),
      ],
    );
  }
}

enum _RoutineAction { start, edit, rename, duplicate, share, move, delete }

/// A routine, compact (owner, 22 Oct: Routines felt dense, and it is where
/// routines are made and changed; workouts start from Home): the name, with
/// "Up next" beside it, then a small ▶ and ⋯ at the top right; under them,
/// across the card, one quiet line (when it was last done, its exercises,
/// about how long) and its exercises on one line. The ▶ is the card's
/// Start, tonal and small (a list of Starts would be a screen of primary
/// buttons); a routine with no exercises has Add exercises there instead.
/// Tap to edit; hold and drag to reorder (or into another folder or
/// program; no handle since 22 Oct); swipe left to delete; ⋯ for Start workout
/// (owner, 18 Oct: looked for there too; the same [startWorkout] as the
/// card's and Home's, so a workout still open asks first), Edit, Rename,
/// Duplicate, Share, Move to… (another program, or a folder, which takes a
/// program's day out of it; not the one day a running program has left)
/// and Delete. Delete
/// asks nothing: its workouts stay, and the snackbar's Undo brings the
/// routine back as it was. The one Home's Up next offers says "Up next"
/// by its name, as Home's card does: starting another day of a program
/// moves its rotation on from that day.
class _RoutineCard extends StatelessWidget {
  const _RoutineCard({
    required this.routine,
    required this.index,
    required this.lastDone,
    this.upNext = false,
    this.onCopied,
  });

  final Routine routine;
  final int index;
  final DateTime? lastDone;
  final bool upNext;

  /// Shows a program day's copy, which goes to "My routines".
  final ValueChanged<Routine>? onCopied;

  /// Duplicate, almost always the first step of a variant: the snackbar
  /// says where the copy went when that isn't right after this card (a
  /// program day's goes to "My routines", brought into view), and offers
  /// Rename, held while a screen reader is on as an Undo is.
  Future<void> _duplicate(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final reader = MediaQuery.accessibleNavigationOf(context);
    try {
      final copy = await context.read<RoutineStore>().duplicate(routine);
      if (!context.mounted) return;
      final moved = routine.programId != null;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(moved
              ? tr('Saved "{0}" in {1}.', [copy.name, tr(RoutineSection.mineTitle)])
              : tr('Saved "{0}".', [copy.name])),
          persist: reader,
          action: SnackBarAction(
            label: tr('Rename'),
            onPressed: () {
              if (!context.mounted) return;
              final now = context.read<RoutineStore>().find(copy.id);
              if (now != null) renameRoutine(context, now);
            },
          ),
        ));
      if (moved) onCopied?.call(copy);
    } catch (_) {
      if (context.mounted) showSnack(context, tr('Couldn\'t duplicate "{0}".', [routine.name]));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final store = context.watch<RoutineStore>();
    final routineItems = store.itemsFor(routine.id);
    final library = context.watch<LibraryStore>();
    final items = routineItems.length;
    // Home's figure for its next workout, the same way (Settings' rests).
    final estimate = WorkoutEstimate.labelFor(routineItems,
        library: library, training: context.watch<TrainingProfile>());
    final names = routineItems
        .map((i) => library.find(i.exerciseId)?.displayName)
        .whereType<String>()
        .join(listComma);
    void edit() => openRoutineBuilder(context, routine: routine);
    final start = items == 0
        ? IconButton.filledTonal(
            tooltip: tr('Add exercises'),
            onPressed: edit,
            icon: Icon(AppIcons.add),
          )
        : IconButton.filledTonal(
            tooltip: tr('Start workout'),
            onPressed: () => startWorkout(context, routine: routine),
            icon: const Icon(Icons.play_arrow_rounded),
          );

    return GlassPanel(
      padding: const EdgeInsetsDirectional.fromSTEB(
          AppSpacing.cardInset, AppSpacing.xs, AppSpacing.xs, AppSpacing.md),
      onTap: edit,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(routine.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                    ),
                    if (upNext) ...[
                      const SizedBox(width: AppSpacing.sm),
                      Text(tr('Up next'),
                          style: TextStyle(color: p.accentText, fontSize: 13, fontWeight: FontWeight.w700)),
                    ],
                  ],
                ),
              ),
              start,
              PopupMenuButton<_RoutineAction>(
                tooltip: tr('More'),
                icon: Icon(AppIcons.more, color: p.textSecondary),
                color: Color.alphaBlend(p.glassFillStrong, p.base),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  side: BorderSide(color: p.glassBorder),
                ),
                onSelected: (a) => switch (a) {
                  _RoutineAction.start => startWorkout(context, routine: routine),
                  _RoutineAction.edit => edit(),
                  _RoutineAction.rename => renameRoutine(context, routine),
                  _RoutineAction.duplicate => _duplicate(context),
                  _RoutineAction.share => shareRoutine(context, routine),
                  _RoutineAction.move => showMoveToSheet(context, routine),
                  // Its folder stays if this was the last routine in it.
                  _RoutineAction.delete => deleteRoutineWithUndo(context, routine),
                },
                itemBuilder: (_) => [
                  // As the card's ▶: a routine with no exercises has Add
                  // exercises instead.
                  if (items > 0)
                    PopupMenuItem(value: _RoutineAction.start, child: Text(tr('Start workout'))),
                  PopupMenuItem(value: _RoutineAction.edit, child: Text(tr('Edit'))),
                  PopupMenuItem(value: _RoutineAction.rename, child: Text(tr('Rename'))),
                  PopupMenuItem(value: _RoutineAction.duplicate, child: Text(tr('Duplicate'))),
                  // A routine with no exercises has nothing to share.
                  if (items > 0)
                    PopupMenuItem(value: _RoutineAction.share, child: Text(tr('Share'))),
                  // To another program or a folder; the one day a running
                  // program has left stays with it.
                  if (store.canMove(routine))
                    PopupMenuItem(value: _RoutineAction.move, child: Text(tr('Move to…'))),
                  PopupMenuItem(
                    value: _RoutineAction.delete,
                    child: Text(tr('Delete'), style: TextStyle(color: p.dangerText)),
                  ),
                ],
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsetsDirectional.only(end: AppSpacing.cardInset - AppSpacing.xs),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Quiet, so the name leads; wraps at large text rather than
                // losing the time.
                Text(
                  [lastDoneLabel(lastDone), plural(items, 'exercise'), ?estimate].join(' · '),
                  style: TextStyle(color: p.textSecondary, fontSize: 13, fontWeight: FontWeight.w600),
                ),
                if (names.isNotEmpty)
                  Text(names,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: p.textSecondary, fontSize: 13)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
