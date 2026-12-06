import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/exercise.dart';
import '../models/exercise_tracking.dart';
import '../models/experience_level.dart';
import '../models/muscle.dart';
import '../models/routine.dart';
import '../models/workout_session.dart';
import '../services/exercise_search.dart';
import '../services/import/exercise_matcher.dart';
import '../state/favorites_store.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../state/training_profile.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/validators.dart';
import '../widgets/adaptive.dart';
import '../widgets/barbell.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/custom_exercise_actions.dart';
import '../widgets/favorite_button.dart';
import '../widgets/glass.dart';
import '../widgets/keyboard_dismiss.dart';
import '../widgets/muscle_grid.dart';
import '../widgets/undo_snack.dart';
import 'exercise_detail_screen.dart';
import '../l10n/l10n.dart';

/// The exercise library: the Exercises tab (`ExercisesScreen`), and the body
/// of [ExerciseLibraryScreen].
///
/// A [SearchBar] (synonyms, stems and the lifter's own history rank the
/// results: `ExerciseSearch`), Hevy's two filters (muscle and equipment)
/// plus Favorites, the lifter's own exercises, "Beginner-friendly" and
/// (outside pick mode, once there are any) the ones they hid, and a sort
/// sheet. With no search or filter it browses: Recent, a "Browse by muscle"
/// grid, then every exercise.
///
/// "Beginner-friendly" (roadmap §4.9, `LibraryStore.beginnerFriendlyIds`)
/// is on by itself for a Beginner while they browse with nothing typed, and
/// combines with the muscle and equipment filters; "378 beginner-friendly ·
/// Show all 876" says what it leaves out. Typing searches everything, the
/// beginner-friendly matches (and the lifter's own) lifted above the rest
/// that match about as well. The lifter's own lists (Favorites, My
/// exercises, Hidden) show whole unless the chip was turned on by hand. A
/// tap on the chip is the lifter's choice from then on, at any level.
///
/// Browsing, a tap opens the exercise's details and the ★ stars it. In
/// [pickMode] a tap toggles the exercise ([onToggle]), the ⓘ previews it;
/// the caller keeps the selection and passes it back as [selected]. "New
/// exercise" is [ExerciseLibraryViewState.createCustom], which the
/// caller's own button calls through a `GlobalKey`: picking, it reports
/// what it created to [onCreated]; browsing, it opens its How to.
class ExerciseLibraryView extends StatefulWidget {
  const ExerciseLibraryView({
    super.key,
    this.pickMode = false,
    this.alreadyAdded = const {},
    this.added = const {},
    this.selected = const {},
    this.onToggle,
    this.onCreated,
    this.bottomPadding = AppSpacing.xl,
    this.scrollController,
  });

  final bool pickMode;

  /// Exercises that can't be picked (one already in the workout, for
  /// "Replace exercise"): shown, marked "Added", without a checkbox.
  final Set<String> alreadyAdded;

  /// Exercises already in the routine or workout that can be picked again
  /// (the same exercise twice, P7): marked "Added", with their checkbox.
  final Set<String> added;

  /// Ids of the exercises picked so far.
  final Set<String> selected;
  final ValueChanged<Exercise>? onToggle;

  /// Called with an exercise the lifter just created.
  final ValueChanged<Exercise>? onCreated;

  /// Space after the last row, e.g. to clear a floating tab bar.
  final double bottomPadding;

  /// The list's controller, when its owner scrolls it (the Exercises tab:
  /// a re-tap of the tab, iOS's tap on the status bar); else its own.
  final ScrollController? scrollController;

  /// How many recently done exercises lead the browse page.
  static const recentCount = 5;

  @override
  State<ExerciseLibraryView> createState() => ExerciseLibraryViewState();
}

class ExerciseLibraryViewState extends State<ExerciseLibraryView>
    with AutomaticKeepAliveClientMixin {
  final _search = TextEditingController();
  ScrollController? _ownScroll;
  ScrollController get _scroll => widget.scrollController ?? (_ownScroll ??= ScrollController());
  String? _muscle;
  String? _equipment;
  bool _favoritesOnly = false;
  bool _customOnly = false;

  /// One of [_muscle]'s muscles ("Legs · Hamstrings", [_partChips]).
  Muscle? _part;

  /// "Beginner-friendly" as the lifter set it; null follows the level
  /// ([_beginnerOn]).
  bool? _beginnerChoice;

  /// Showing the exercises the lifter hid instead of the library.
  bool _hiddenOnly = false;
  LibrarySort _sort = LibrarySort.relevance;

  // What [_usage] was last built from, to rebuild it only when they change.
  List<WorkoutSession>? _usageSessions;
  List<Routine>? _usageRoutines;
  Map<String, ExerciseUsage> _usage = const {};

  // Keeps the search, filters and sort while a page beside it shows.
  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _search.dispose();
    _ownScroll?.dispose();
    super.dispose();
  }

  String get _query => _search.text.trim();
  bool get _filtered =>
      _muscle != null || _equipment != null || _favoritesOnly || _customOnly || _hiddenOnly;
  bool get _browsing => _query.isEmpty && !_filtered;

  /// Changes what is listed, from the top.
  void _update(VoidCallback change) {
    setState(change);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _clearFilters() => _update(() {
        _muscle = null;
        _equipment = null;
        _favoritesOnly = false;
        _customOnly = false;
        _hiddenOnly = false;
        _part = null;
        _beginnerChoice = null;
      });

  /// Whether "Beginner-friendly" filters the list: as the lifter set it, or
  /// for a [beginner] browsing with nothing typed, unless they are looking
  /// at one of their own lists ([ownList], or the Favorites, My exercises
  /// and Hidden filters).
  bool _beginnerOn(bool beginner, {bool ownList = false}) =>
      _beginnerChoice ??
      (beginner &&
          _query.isEmpty &&
          !ownList &&
          !_favoritesOnly &&
          !_customOnly &&
          !_hiddenOnly);

  /// Opens the "New exercise" sheet, prefilled from the search and the
  /// filters, and reports what it created to [ExerciseLibraryView.onCreated];
  /// browsing, it opens the exercise's How to, which says it was made and
  /// is where single side, notes and a machine photo are set.
  Future<void> createCustom() async {
    final created = await showGlassSheet<Exercise>(
      context,
      builder: (_) => _NewExerciseForm(
        initialName: _nameFromQuery(_search.text),
        initialGroup: _muscle,
        initialEquipment: _equipment,
        initialMain: _part,
      ),
    );
    if (created == null || !mounted) return;
    if (widget.onCreated case final onCreated?) {
      onCreated(created);
    } else {
      unawaited(openExerciseDetail(context, created, tab: ExerciseDetailTab.howTo));
    }
  }

  /// What was searched for, as a name: "cable fly" becomes "Cable Fly".
  /// Letters after the first are kept, so "DB row" stays "DB Row".
  static String _nameFromQuery(String query) => query
      .trim()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .map((w) => w[0].toUpperCase() + w.substring(1))
      .join(' ');

  /// How much the lifter uses each exercise, from finished workouts and
  /// saved routines.
  Map<String, ExerciseUsage> _usageFrom(HistoryStore history, RoutineStore routines) {
    if (!identical(history.sessions, _usageSessions) ||
        !identical(routines.routines, _usageRoutines)) {
      _usageSessions = history.sessions;
      _usageRoutines = routines.routines;
      _usage = ExerciseUsage.from(
        finished: history.sessions,
        setsBySession: history.setsBySession,
        routineExerciseIds: [
          for (final r in routines.routines)
            for (final i in routines.itemsFor(r.id)) i.exerciseId,
        ],
      );
    }
    return _usage;
  }

  Future<void> _chooseSort() async {
    final chosen = await showGlassSheet<LibrarySort>(
      context,
      builder: (_) => _SortSheet(current: _sort),
    );
    if (chosen != null && chosen != _sort) _update(() => _sort = chosen);
  }

  /// The muscle sheet; counts follow the equipment filter, so the two
  /// combine.
  Future<void> _chooseMuscle(List<Exercise> visible) async {
    final counts = _countBy(visible.where((e) => _equipment == null || e.equipmentType == _equipment),
        (e) => e.muscleGroup);
    final chosen = await showGlassSheet<String>(
      context,
      builder: (_) => _FacetSheet(
        title: tr('Muscle'),
        allLabel: tr('All muscles'),
        options: [
          for (final g in MuscleGroups.all)
            if ((counts[g] ?? 0) > 0 || g == _muscle) (g, counts[g] ?? 0),
        ],
        total: counts.values.fold(0, (a, b) => a + b),
        current: _muscle,
        art: true,
      ),
    );
    if (chosen != null) {
      _update(() {
        final group = chosen.isEmpty ? null : chosen;
        if (group != _muscle) _part = null;
        _muscle = group;
      });
    }
  }

  Future<void> _chooseEquipment(List<Exercise> visible) async {
    final counts = _countBy(
        visible.where((e) =>
            _part != null ? e.primaryMuscleList.contains(_part) : _muscle == null || e.muscleGroup == _muscle),
        (e) => e.equipmentType);
    final chosen = await showGlassSheet<String>(
      context,
      builder: (_) => _FacetSheet(
        title: tr('Equipment'),
        allLabel: tr('All equipment'),
        options: [
          for (final t in {...EquipmentTypes.all, ...counts.keys})
            if ((counts[t] ?? 0) > 0 || t == _equipment) (t, counts[t] ?? 0),
        ],
        total: counts.values.fold(0, (a, b) => a + b),
        current: _equipment,
      ),
    );
    if (chosen != null) _update(() => _equipment = chosen.isEmpty ? null : chosen);
  }

  static Map<String, int> _countBy(Iterable<Exercise> list, String Function(Exercise) key) {
    final counts = <String, int>{};
    for (final e in list) {
      counts.update(key(e), (n) => n + 1, ifAbsent: () => 1);
    }
    return counts;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final p = context.palette;
    final store = context.watch<LibraryStore>();
    final usage = _usageFrom(context.watch<HistoryStore>(), context.watch<RoutineStore>());
    final favorites = context.read<FavoritesStore>();
    // Recent's Clear redraws the page.
    context.select<SettingsController, DateTime?>((s) => s.recentExercisesClearedAt);
    final beginner = context.select<TrainingProfile, bool>(
        (t) => t.effectiveLevel == ExperienceLevel.beginner);
    final beginnerOn = _beginnerOn(beginner);
    final visible = [for (final e in store.all) if (!e.isArchived) e];
    final hasCustom = visible.any((e) => e.isCustom);
    final hiddenCount = store.hiddenExercises.length;
    // What the filter sheets count: the hidden ones while they are shown,
    // the beginner-friendly ones while the chip is on.
    final pool = [
      for (final e in _hiddenOnly ? store.hiddenExercises : visible)
        if (!beginnerOn || store.beginnerFriendlyIds.contains(e.id)) e,
    ];
    final beginnerChip = FilterChip(
      avatar: Icon(Icons.school_outlined,
          color: beginnerOn ? p.selectionEdge : p.textSecondary),
      label: _ChipLabel(tr('Beginner-friendly'), chosen: beginnerOn),
      selected: beginnerOn,
      onSelected: (v) => _update(() => _beginnerChoice = v),
    );

    return Column(
      children: [
        const SizedBox(height: AppSpacing.sm),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: _LibrarySearchBar(
            controller: _search,
            hint: tr('Search {0} exercises', [visible.length]),
            onChanged: () => _update(() {}),
            onClear: () => _update(_search.clear),
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        SizedBox(
          // The chips' 48 dp tap targets.
          height: 48,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            children: [
              // A Beginner's own filter leads, where a narrow phone shows
              // it; for the others it comes last.
              if (beginner) ...[beginnerChip, const SizedBox(width: AppSpacing.sm)],
              _FacetChip(
                label: _muscle == null
                    ? tr('All muscles')
                    : _part == null
                        ? trMuscle(_muscle!)
                        : '${trMuscle(_muscle!)} · ${_part!.label}',
                chosen: _muscle != null,
                clearTooltip: tr('Clear muscle filter'),
                onOpen: () => _chooseMuscle(pool),
                onClear: () => _update(() {
                  _muscle = null;
                  _part = null;
                }),
              ),
              const SizedBox(width: AppSpacing.sm),
              _FacetChip(
                label: _equipment != null ? tr(_equipment!) : tr('All equipment'),
                chosen: _equipment != null,
                clearTooltip: tr('Clear equipment filter'),
                onOpen: () => _chooseEquipment(pool),
                onClear: () => _update(() => _equipment = null),
              ),
              const SizedBox(width: AppSpacing.sm),
              FilterChip(
                avatar: Icon(_favoritesOnly ? Icons.star_rounded : Icons.star_outline_rounded,
                    color: _favoritesOnly ? p.selectionEdge : p.textSecondary),
                label: _ChipLabel(tr('Favorites'), chosen: _favoritesOnly),
                selected: _favoritesOnly,
                onSelected: (v) => _update(() => _favoritesOnly = v),
              ),
              if (hasCustom || _customOnly) ...[
                const SizedBox(width: AppSpacing.sm),
                FilterChip(
                  label: _ChipLabel(tr('My exercises'), chosen: _customOnly),
                  selected: _customOnly,
                  onSelected: (v) => _update(() => _customOnly = v),
                ),
              ],
              // Hidden exercises can be found (and shown again) here; the
              // picker never offers them.
              if (!widget.pickMode && (hiddenCount > 0 || _hiddenOnly)) ...[
                const SizedBox(width: AppSpacing.sm),
                FilterChip(
                  avatar: Icon(Icons.visibility_off_outlined,
                      color: _hiddenOnly ? p.selectionEdge : p.textSecondary),
                  label: _ChipLabel(tr('Hidden ({0})', [hiddenCount]), chosen: _hiddenOnly),
                  selected: _hiddenOnly,
                  onSelected: (v) => _update(() => _hiddenOnly = v),
                ),
              ],
              if (!beginner) ...[const SizedBox(width: AppSpacing.sm), beginnerChip],
            ],
          ),
        ),
        Expanded(
          // Every star change: the Favorites filter and count follow it.
          child: ValueListenableBuilder(
            valueListenable: favorites.listenable(),
            builder: (context, _, _) => LayoutBuilder(
              builder: (context, c) => CustomScrollView(
                controller: _scroll,
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                        AppSpacing.lg, 0, AppSpacing.lg, widget.bottomPadding),
                    sliver: SliverMainAxisGroup(
                      slivers: _browsing
                          ? _browse(store, visible, usage, favorites, c.maxWidth,
                              beginner: beginner)
                          : _results(store, usage, favorites, c.maxWidth, beginner: beginner, pool: pool),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget get _sortButton => AdaptiveTextButton(
        label: tr('Sort: {0}', [tr(_sort.label)]),
        onPressed: _chooseSort,
      );

  /// "378 beginner-friendly · Show all 876" while the chip filters: how many
  /// it shows of the [total] the other filters and the search leave.
  Widget _beginnerLine(int shown, int total) => Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.cardInset, AppSpacing.xs, 0, 0),
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(tr('{0} beginner-friendly · ', [shown]), style: context.secondaryText),
            AdaptiveTextButton(
              label: tr('Show all {0}', [total]),
              onPressed: () => _update(() => _beginnerChoice = false),
            ),
          ],
        ),
      );

  Future<void> _clearRecent() async {
    final settings = context.read<SettingsController>();
    final messenger = ScaffoldMessenger.of(context);
    final before = settings.recentExercisesClearedAt;
    await settings.clearRecentExercises();
    showUndoSnack(messenger, tr('Recent cleared'), undo: () => settings.restoreRecentExercisesCleared(before));
  }

  /// No search, no filter: Recent, the grid, then everything (the
  /// beginner-friendly exercises while that chip is on).
  List<Widget> _browse(LibraryStore store, List<Exercise> visible,
      Map<String, ExerciseUsage> usage, FavoritesStore favorites, double width,
      {required bool beginner}) {
    final beginnerOn = _beginnerOn(beginner);
    final friendly = store.beginnerFriendlyIds;
    bool inMuscleTiles(Exercise e) => !beginnerOn || friendly.contains(e.id);
    // Favorites and My exercises open whole unless the chip was set by hand.
    final ownOn = _beginnerOn(beginner, ownList: true);
    bool inOwnTiles(Exercise e) => !ownOn || friendly.contains(e.id);
    // "Recently used" lists them first anyway.
    // Since Recent was last cleared (its Clear).
    final cleared = context.read<SettingsController>().recentExercisesClearedAt;
    final recent = _sort == LibrarySort.recent
        ? const <Exercise>[]
        : ([
            for (final MapEntry(:key, :value) in usage.entries)
              if (value.lastUsed case final used? when cleared == null || !used.isBefore(cleared))
                (store.find(key), used),
          ]..sort((a, b) => b.$2.compareTo(a.$2)))
            .map((r) => r.$1)
            .whereType<Exercise>()
            .where((e) => !e.isArchived)
            .take(ExerciseLibraryView.recentCount)
            .toList();
    final byMuscle = _countBy(visible.where(inMuscleTiles), (e) => e.muscleGroup);
    final starred = favorites.ids;
    final tiles = [
      for (final g in MuscleGroups.all)
        BrowseTile(
          label: trMuscle(g),
          group: g,
          count: byMuscle[g] ?? 0,
          onTap: () => _update(() => _muscle = g),
        ),
      BrowseTile(
        label: tr('Favorites'),
        icon: Icons.star_rounded,
        count: visible.where((e) => starred.contains(e.id) && inOwnTiles(e)).length,
        onTap: () => _update(() => _favoritesOnly = true),
      ),
      BrowseTile(
        label: tr('My exercises'),
        icon: Icons.edit_note_rounded,
        count: visible.where((e) => e.isCustom && inOwnTiles(e)).length,
        onTap: () => _update(() => _customOnly = true),
      ),
    ];
    final all = store.search(usage: usage, sort: _sort, beginnerOnly: beginnerOn);
    return [
      if (beginnerOn)
        SliverToBoxAdapter(child: _beginnerLine(all.length, visible.length)),
      if (recent.isNotEmpty) ...[
        SliverToBoxAdapter(
          child: SectionLabel(
            tr('Recent'),
            // Clear offers Undo (owner, UX round 1: "an undo for removing
            // anything"). Not in the picker: there it sits right above the
            // rows a thumb reaches for, and the snackbar would cover the
            // pinned Add button.
            trailing: widget.pickMode ? null : AdaptiveTextButton(label: tr('Clear'), onPressed: _clearRecent),
          ),
        ),
        _rows(recent, width),
      ],
      SliverToBoxAdapter(child: SectionLabel(tr('Browse by muscle'))),
      SliverToBoxAdapter(child: MuscleGrid(tiles: tiles)),
      SliverToBoxAdapter(
        child: _ListHeader(beginnerOn ? tr('Beginner-friendly') : tr('All exercises'), sort: _sortButton),
      ),
      _rows(all, width),
    ];
  }

  /// A search or a filter: what matches, or why nothing does. A Beginner's
  /// search lifts the beginner-friendly matches and their own exercises
  /// (`LibraryStore.search`'s `beginnerFirst`).
  List<Widget> _results(LibraryStore store, Map<String, ExerciseUsage> usage,
      FavoritesStore favorites, double width,
      {required bool beginner, required List<Exercise> pool}) {
    final beginnerOn = _beginnerOn(beginner);
    final parts = _partChips(pool);
    List<Exercise> find({required bool beginnerOnly}) => store.search(
          query: _query,
          // A muscle wherever it is filed (the one triceps exercise under
          // Shoulders is a triceps one), as its chip counted it.
          muscleGroup: _part == null ? _muscle : null,
          primaryMuscle: _part,
          equipment: _equipment,
          ids: _favoritesOnly ? favorites.ids : null,
          customOnly: _customOnly,
          hidden: _hiddenOnly,
          beginnerOnly: beginnerOnly,
          beginnerFirst: beginner,
          usage: usage,
          sort: _sort,
        );
    final results = find(beginnerOnly: beginnerOn);
    final total = beginnerOn ? find(beginnerOnly: false).length : results.length;
    if (results.isEmpty) {
      return [
        ?parts,
        SliverToBoxAdapter(
            child: _noMatch(store, favorites, beginnerHidden: beginnerOn ? total : 0)),
      ];
    }
    // The keyboard up: the count on a short line, so the results get what
    // the keyboard leaves (on a small phone, under one row otherwise); the
    // beginner line, when it shows, already counts them. The window's
    // inset: a Scaffold above takes the keyboard out of the body's
    // MediaQuery, and resizes the body, which rebuilds this list.
    final typing = View.of(context).viewInsets.bottom > 0;
    return [
      ?parts,
      if (beginnerOn) SliverToBoxAdapter(child: _beginnerLine(results.length, total)),
      if (!typing || !beginnerOn)
        SliverToBoxAdapter(
            child: _ListHeader(plural(results.length, 'exercise'), sort: _sortButton, compact: typing)),
      _rows(results, width),
    ];
  }

  /// Back, Arms or Legs chosen, with nothing typed: its muscles as chips
  /// ("All 296 · Quads 146 · Hamstrings 79"), so a lifter told hamstrings
  /// are low this week gets a hamstring list. Its muscles are the ones
  /// Trends counts the group's hard sets in (neck with Back), wherever an
  /// exercise is filed, counted in [pool] within the equipment filter as
  /// the sheets count; one without muscle data shows under All only. They
  /// scroll away with the results, costing the picker no fixed height.
  Widget? _partChips(List<Exercise> pool) {
    final group = _muscle;
    if (group == null || _query.isNotEmpty) return null;
    final inEquipment = [for (final e in pool) if (_equipment == null || e.equipmentType == _equipment) e];
    final counts = {
      for (final m in Muscle.values)
        if (m.bucket.muscleGroup == group) m: inEquipment.where((e) => e.primaryMuscleList.contains(m)).length,
    }..removeWhere((m, n) => n == 0 && m != _part);
    if (counts.length < 2 && _part == null) return null;
    final all = inEquipment.where((e) => e.muscleGroup == group).length;
    Widget chip(String label, bool selected, VoidCallback onTap) =>
        ChoiceChip(label: Text(label), selected: selected, onSelected: (_) => onTap());
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.only(top: AppSpacing.sm),
        child: Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          children: [
            chip(tr('All {0}', [all]), _part == null, () => _update(() => _part = null)),
            for (final MapEntry(key: m, value: n) in counts.entries)
              chip('${m.label} $n', _part == m, () => _update(() => _part = m)),
          ],
        ),
      ),
    );
  }

  /// Why nothing matches. [beginnerHidden] is how many would with
  /// "Beginner-friendly" off.
  Widget _noMatch(LibraryStore store, FavoritesStore favorites, {int beginnerHidden = 0}) {
    final p = context.palette;
    final String message;
    final Widget action;
    // What the search finds with no filter on.
    var elsewhere = 0;
    // A hidden exercise the search would find: the picker has no Hidden
    // chip, so this is its way back, rather than a second one made.
    final hiddenMatch =
        _query.isEmpty || _hiddenOnly ? null : store.search(query: _query, hidden: true).firstOrNull;
    if (beginnerHidden > 0) {
      message = tr('No beginner-friendly exercises match.');
      action = GlassButton(
        label: tr('Show all {0}', [beginnerHidden]),
        icon: Icons.filter_alt_off_rounded,
        onPressed: () => _update(() => _beginnerChoice = false),
      );
    } else if (_query.isNotEmpty && _filtered && (elsewhere = store.search(query: _query).length) > 0) {
      // A filter left on (Chest, then "squat"): the beginner escape's "Show
      // all N", not Create, which would make a second Back Squat. The app
      // bar's New exercise still creates one. With a search typed nothing
      // turns Beginner-friendly back on, so N is what the list then shows.
      message = tr('No exercises match these filters.');
      action = GlassButton(
        label: tr('Show all {0}', [elsewhere]),
        icon: Icons.filter_alt_off_rounded,
        onPressed: _clearFilters,
      );
    } else if (hiddenMatch != null) {
      message = tr('You hid {0}.', [hiddenMatch.displayName]);
      action = GlassButton(
        label: tr('Show {0} again', [hiddenMatch.displayName]),
        icon: Icons.visibility_outlined,
        onPressed: () => store.setHidden(hiddenMatch.id, false),
      );
    } else if (_query.isNotEmpty) {
      message = tr('No exercises match.');
      action = GlassButton(label: tr('Create "{0}"', [_query]), icon: Icons.add_rounded, onPressed: createCustom);
    } else if (_hiddenOnly && store.hiddenExercises.isEmpty) {
      message = tr('Nothing is hidden. Exercises you hide from the library wait here.');
      action = GlassButton(
          label: tr('Clear filters'), icon: Icons.filter_alt_off_rounded, onPressed: _clearFilters);
    } else if (_favoritesOnly && favorites.length == 0) {
      // The picker's rows have no ☆ (only ⓘ and a checkbox): its star is on
      // the exercise's page.
      message = widget.pickMode
          ? tr('No favorites yet. Open an exercise with ⓘ and tap its ☆ to keep it here.')
          : tr('No favorites yet. Tap ☆ on an exercise to keep it here.');
      action = GlassButton(
          label: tr('Clear filters'), icon: Icons.filter_alt_off_rounded, onPressed: _clearFilters);
    } else if (_customOnly && _muscle == null && _equipment == null && !_favoritesOnly) {
      message = tr('You haven\'t made any exercises yet.');
      action = GlassButton(label: tr('New exercise'), icon: Icons.add_rounded, onPressed: createCustom);
    } else {
      message = tr('No exercises match these filters.');
      action = GlassButton(
          label: tr('Clear filters'), icon: Icons.filter_alt_off_rounded, onPressed: _clearFilters);
    }
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xl),
      child: Column(
        children: [
          Text(message, textAlign: TextAlign.center, style: TextStyle(color: p.textSecondary)),
          const SizedBox(height: AppSpacing.md),
          action,
        ],
      ),
    );
  }

  /// [list] as rows: as many ~360 dp columns as fit, built lazily.
  Widget _rows(List<Exercise> list, double width) {
    final cols =
        ((width - AppSpacing.lg * 2 + AppSpacing.sm) / (360 + AppSpacing.sm)).floor().clamp(1, 3);
    Widget row(Exercise e) {
      final added = widget.alreadyAdded.contains(e.id);
      return _ExerciseRow(
        exercise: e,
        pickMode: widget.pickMode,
        added: added,
        inUse: widget.pickMode && !added && widget.added.contains(e.id),
        selected: widget.selected.contains(e.id),
        onTap: widget.pickMode
            ? (added ? null : () => widget.onToggle?.call(e))
            : () => openExerciseDetail(context, e),
        // H17's ⓘ: the exercise's detail (H18), without picking it.
        onInfo: () => openExerciseDetail(context, e),
      );
    }

    return SliverList.builder(
      itemCount: (list.length / cols).ceil(),
      itemBuilder: (context, r) => Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.sm),
        child: cols == 1
            ? row(list[r])
            : IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var k = 0; k < cols; k++) ...[
                      if (k > 0) const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: r * cols + k < list.length
                            ? row(list[r * cols + k])
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ),
      ),
    );
  }
}

/// The library's [SearchBar], with a clear button once something is typed.
///
/// The bar's text field is only a line tall, so the bar is merged into one
/// node for screen readers: the whole 52 dp bar is the field, named
/// "Search" (the hint names it only while it is empty). The clear button
/// sits over the bar rather than in it, so it stays its own button.
///
/// Its keyboard has a Search key to close it, so iOS's Done bar is left
/// out ([KeyboardDismissScope.barless]): in the picker those 44 dp are a
/// row of results.
class _LibrarySearchBar extends StatefulWidget {
  const _LibrarySearchBar({
    required this.controller,
    required this.hint,
    required this.onChanged,
    required this.onClear,
  });

  final TextEditingController controller;
  final String hint;
  final VoidCallback onChanged;
  final VoidCallback onClear;

  @override
  State<_LibrarySearchBar> createState() => _LibrarySearchBarState();
}

class _LibrarySearchBarState extends State<_LibrarySearchBar> {
  final _focus = FocusNode(debugLabel: 'library search');

  @override
  void initState() {
    super.initState();
    _focus.addListener(_registerBarless);
  }

  @override
  void dispose() {
    final barless = KeyboardDismissScope.barless;
    if (barless.value == _focus) {
      // The tree is locked while this unmounts, so the scope can't rebuild yet.
      scheduleMicrotask(() {
        if (barless.value == _focus) barless.value = null;
      });
    }
    _focus.dispose();
    super.dispose();
  }

  void _registerBarless() {
    final barless = KeyboardDismissScope.barless;
    if (_focus.hasFocus) {
      barless.value = _focus;
    } else if (barless.value == _focus) {
      barless.value = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final typed = controller.text.isNotEmpty;
    return Stack(
      alignment: AlignmentDirectional.centerEnd,
      children: [
        MergeSemantics(
          child: Semantics(
            label: tr('Search'),
            child: SearchBar(
              controller: controller,
              focusNode: _focus,
              hintText: widget.hint,
              leading: Icon(Icons.search_rounded, color: context.palette.textSecondary),
              // Room for the clear button on top.
              trailing: [if (typed) const SizedBox(width: 36)],
              textInputAction: TextInputAction.search,
              onChanged: (_) => widget.onChanged(),
            ),
          ),
        ),
        if (typed)
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 2),
            child: IconButton(
              tooltip: tr('Clear search'),
              icon: const Icon(Icons.close_rounded),
              onPressed: widget.onClear,
            ),
          ),
      ],
    );
  }
}

/// A [SectionLabel] with the sort button on its line, or on the next line
/// when both don't fit (large text on a small phone).
class _ListHeader extends StatelessWidget {
  const _ListHeader(this.title, {required this.sort, this.compact = false});
  final String title;
  final Widget sort;

  /// While the keyboard is up: the title alone, small, with little room
  /// around it (about 26 dp, not 80); the sort is there once it is down.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (compact) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.cardInset, AppSpacing.xs, AppSpacing.cardInset, AppSpacing.xs),
        child: Text(title, style: context.secondaryText),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.cardInset, AppSpacing.xl, AppSpacing.cardInset, AppSpacing.sm),
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(title, style: AppType.title(22, color: context.palette.textPrimary)),
            sort,
          ],
        ),
      ),
    );
  }
}

/// A chip's text, bold once it is on.
class _ChipLabel extends StatelessWidget {
  const _ChipLabel(this.text, {required this.chosen});
  final String text;
  final bool chosen;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: TextStyle(fontWeight: chosen ? FontWeight.w700 : FontWeight.w500));
}

/// Hevy's filter button: "All muscles ▾" opens the choices; once one is
/// chosen it reads "Chest", lights up, and gains a ✕ that clears it.
class _FacetChip extends StatelessWidget {
  const _FacetChip({
    required this.label,
    required this.chosen,
    required this.clearTooltip,
    required this.onOpen,
    required this.onClear,
  });

  final String label;
  final bool chosen;
  final String clearTooltip;
  final VoidCallback onOpen;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return FilterChip(
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ChipLabel(label, chosen: chosen),
          if (!chosen) ...[
            const SizedBox(width: 2),
            Icon(Icons.arrow_drop_down_rounded, size: 20, color: context.palette.textSecondary),
          ],
        ],
      ),
      selected: chosen,
      onSelected: (_) => onOpen(),
      onDeleted: chosen ? onClear : null,
      deleteIcon: const Icon(Icons.close_rounded, size: 18),
      deleteButtonTooltipMessage: clearTooltip,
    );
  }
}

/// One choice out of a few: Relevance, A–Z or Recently used.
class _SortSheet extends StatelessWidget {
  const _SortSheet({required this.current});
  final LibrarySort current;

  static String _explain(LibrarySort s) => switch (s) {
        LibrarySort.relevance => tr('Best match first, then what you do most'),
        LibrarySort.az => tr('By name'),
        LibrarySort.recent => tr('What you did last, first'),
      };

  @override
  Widget build(BuildContext context) {
    return _RadioSheet<LibrarySort>(
      title: tr('Sort by'),
      groupValue: current,
      tiles: [
        for (final s in LibrarySort.values)
          RadioListTile<LibrarySort>.adaptive(
            value: s,
            contentPadding: EdgeInsets.zero,
            title: Text(tr(s.label)),
            subtitle: Text(_explain(s)),
          ),
      ],
    );
  }
}

/// The muscle or equipment choices, with how many exercises each has. Pops
/// the choice, or '' for "All".
class _FacetSheet extends StatelessWidget {
  const _FacetSheet({
    required this.title,
    required this.allLabel,
    required this.options,
    required this.total,
    required this.current,
    this.art = false,
  });

  final String title;
  final String allLabel;
  final List<(String, int)> options;
  final int total;
  final String? current;

  /// Show each muscle group's art.
  final bool art;

  @override
  Widget build(BuildContext context) {
    Widget tile(String value, String label, int count, {String? group}) =>
        RadioListTile<String>.adaptive(
          value: value,
          contentPadding: EdgeInsets.zero,
          title: Text(label),
          subtitle: Text(plural(count, 'exercise')),
          secondary: art
              ? SizedBox.square(
                  dimension: 40,
                  child: group == null
                      ? Icon(Icons.apps_rounded, color: context.palette.textSecondary)
                      : MuscleArt(group: group, size: 40),
                )
              : null,
        );
    return _RadioSheet<String>(
      title: title,
      groupValue: current ?? '',
      tiles: [
        tile('', allLabel, total),
        for (final (value, count) in options) tile(value, trMuscle(value), count, group: value),
      ],
    );
  }
}

/// A glass sheet of radio rows that pops the one tapped.
class _RadioSheet<T> extends StatelessWidget {
  const _RadioSheet({required this.title, required this.groupValue, required this.tiles});

  final String title;
  final T groupValue;
  final List<Widget> tiles;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: AppSpacing.sm),
        Flexible(
          // Rows paint their ink on this, above the sheet's glass.
          child: Material(
            type: MaterialType.transparency,
            child: RadioGroup<T>(
              groupValue: groupValue,
              onChanged: (v) => Navigator.of(context).pop(v),
              child: ListView(shrinkWrap: true, children: tiles),
            ),
          ),
        ),
      ],
    );
  }
}

class _ExerciseRow extends StatelessWidget {
  const _ExerciseRow({
    required this.exercise,
    required this.pickMode,
    required this.added,
    this.inUse = false,
    required this.selected,
    required this.onTap,
    required this.onInfo,
  });

  final Exercise exercise;
  final bool pickMode;

  /// Can't be picked ([ExerciseLibraryView.alreadyAdded]).
  final bool added;

  /// In the routine or workout already, and can be picked again
  /// ([ExerciseLibraryView.added]): an "Added" badge beside its tags.
  final bool inUse;
  final bool selected;
  final VoidCallback? onTap;

  /// Pick mode's ⓘ: the exercise's detail (H18), without picking it.
  final VoidCallback onInfo;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final Widget trailing;
    if (!pickMode) {
      trailing = FavoriteButton(exercise: exercise);
    } else if (added) {
      trailing = Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        child: Text(tr('Added'), style: TextStyle(color: p.textTertiary, fontSize: 12)),
      );
    } else {
      trailing = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: Icon(AppIcons.about),
            color: p.textSecondary,
            tooltip: tr('About {0}', [exercise.displayName]),
            onPressed: onInfo,
          ),
          // The row is the checkbox to a screen reader, with its name.
          ExcludeSemantics(
            // The theme's selection edge on Android; iOS's own checkbox,
            // like its radios.
            child: Checkbox.adaptive(
              value: selected,
              onChanged: (_) => onTap?.call(),
            ),
          ),
        ],
      );
    }

    return Opacity(
      opacity: added ? 0.55 : 1,
      child: GlassPanel(
        radius: AppRadii.md,
        strong: selected,
        padding: const EdgeInsetsDirectional.fromSTEB(
            AppSpacing.md, AppSpacing.sm, AppSpacing.xs, AppSpacing.sm),
        onTap: onTap,
        checked: pickMode && !added ? selected : null,
        child: Row(
          children: [
            ExerciseThumb(
              exercise: exercise,
              size: 44,
              showCameraBadge: exercise.machinePhotoUrl != null,
              // The row reads the name.
              excludeFromSemantics: true,
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(exercise.displayName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 3),
                  Wrap(
                    spacing: 10,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      // Its main muscle ("Hamstrings", Hevy's grey primary
                      // muscle), the dot its group's colour; the group
                      // without muscle data.
                      MuscleTag(exercise.muscleGroup, label: exercise.primaryMuscleList.firstOrNull?.label),
                      Text(exercise.displayEquipment,
                          style: TextStyle(color: p.textSecondary, fontSize: 13)),
                      if (exercise.isCustom) const _CustomBadge(),
                      if (inUse) const _AddedBadge(),
                    ],
                  ),
                ],
              ),
            ),
            trailing,
          ],
        ),
      ),
    );
  }
}

/// Marks an exercise the routine or workout has already, which a tap adds
/// again (the same exercise twice, P7): Hevy's picker keeps such an
/// exercise pickable too. A tick and a word, never colour alone.
class _AddedBadge extends StatelessWidget {
  const _AddedBadge();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.glassFillStrong,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        border: Border.all(color: p.glassBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check_rounded, size: 12, color: p.accentText),
            const SizedBox(width: 3),
            Text(tr('Added'), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: p.accentText)),
          ],
        ),
      ),
    );
  }
}

/// Marks an exercise the lifter made.
class _CustomBadge extends StatelessWidget {
  const _CustomBadge();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.glassFillStrong,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        border: Border.all(color: p.glassBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
        child: Text(tr('Custom'),
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: p.textSecondary)),
      ),
    );
  }
}

class _NewExerciseForm extends StatefulWidget {
  const _NewExerciseForm({this.initialName = '', this.initialGroup, this.initialEquipment, this.initialMain});

  /// Prefilled from the search, so a lifter who searched for an exercise
  /// that isn't there doesn't type its name twice.
  final String initialName;
  final String? initialGroup;
  final String? initialEquipment;

  /// The muscle chip chosen ([ExerciseLibraryViewState._partChips]).
  final Muscle? initialMain;

  @override
  State<_NewExerciseForm> createState() => _NewExerciseFormState();
}

class _NewExerciseFormState extends State<_NewExerciseForm> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.initialName);

  /// The importer's matcher, which guesses from the name what the lifter
  /// hasn't picked: a muscle group a wrong default (Chest) would file the
  /// exercise under, and count its hard sets toward, without a word.
  late final _matcher = ExerciseMatcher(context.read<LibraryStore>().all);
  Timer? _guessing;
  String? _guessedFor;

  /// Null until picked or guessed: none is better than a wrong one.
  late String? _group = widget.initialGroup;
  late String _equipment = EquipmentTypes.all.contains(widget.initialEquipment) ? widget.initialEquipment! : 'Other';
  late Muscle? _main = widget.initialMain;
  late ExerciseTracking _tracking = _guessTracking(_equipment);

  // What the lifter chose, or a filter did (decisions.md: the form starts
  // from the filters): a guess fills only the rest.
  late bool _groupPicked = widget.initialGroup != null;
  late bool _equipmentPicked = EquipmentTypes.all.contains(widget.initialEquipment);
  bool _trackingPicked = false;

  // What holds a guess from the name now ("Guessed from the name").
  bool _groupGuessed = false;
  bool _equipmentGuessed = false;
  bool _trackingGuessed = false;

  /// A library exercise like the name, not surely it ("Copenhagen Plank",
  /// Plank): its setup is one tap, not copied unasked, since a near name
  /// is often another exercise (Nordic Curl isn't a curl).
  Exercise? _like;

  /// The name the lifter already confirmed despite a library exercise
  /// having it.
  String? _libraryNameAccepted;
  /// Single side from the start (F210): a lifter's own single-arm row
  /// would log both sides together, with the switch only on its How to.
  bool _unilateral = false;
  bool _saving = false;
  String? _error;

  /// Bodyweight equipment logs reps of the body; the rest weight × reps.
  static ExerciseTracking _guessTracking(String equipment) =>
      equipment == 'Bodyweight' ? ExerciseTracking.bodyweight : ExerciseTracking.weightReps;

  @override
  void initState() {
    super.initState();
    // The name prefilled from the search is guessed from at once.
    _guess();
    _name.addListener(_nameChanged);
  }

  @override
  void dispose() {
    _guessing?.cancel();
    _name.dispose();
    super.dispose();
  }

  /// A while after typing stops, so the fields don't flicker on each letter.
  void _nameChanged() {
    if (_name.text.trim() == _guessedFor) return;
    _guessing?.cancel();
    _guessing = Timer(const Duration(milliseconds: 300), () {
      if (mounted) setState(_guess);
    });
  }

  /// Fills what isn't picked from the name: a library exercise's own setup
  /// when the name is surely it, else the muscle group and equipment its
  /// words say (tracking following the equipment), else no muscle group
  /// and Other, as the importer does.
  void _guess() {
    final name = _name.text.trim();
    _guessedFor = name;
    final match = name.isEmpty ? null : _matcher.match(name);
    final known = match?.status == MatchStatus.matched ? match!.exercise : null;
    String? group = known?.muscleGroup ?? (name.isEmpty ? null : ExerciseMatcher.guessMuscleGroup(name));
    if (!MuscleGroups.all.contains(group)) group = null;
    String? equipment = known?.equipmentType ?? ExerciseMatcher.equipmentIn(name);
    if (!EquipmentTypes.all.contains(equipment)) equipment = null;
    _like = known == null && match?.status == MatchStatus.check ? match!.exercise : null;
    if (!_groupPicked) {
      _group = group;
      _groupGuessed = group != null;
    }
    if (!_equipmentPicked) {
      _equipment = equipment ?? 'Other';
      _equipmentGuessed = equipment != null;
    }
    if (!_trackingPicked) {
      _tracking = known?.tracking ?? _guessTracking(_equipment);
      _trackingGuessed = known != null || (equipment != null && !_equipmentPicked);
    }
  }

  /// "Set up like Plank": its muscle group, equipment and tracking.
  void _setUpLike(Exercise like) => setState(() {
        if (MuscleGroups.all.contains(like.muscleGroup)) _group = like.muscleGroup;
        if (EquipmentTypes.all.contains(like.equipmentType)) _equipment = like.equipmentType;
        _tracking = like.tracking;
        _groupPicked = _equipmentPicked = _trackingPicked = true;
        _groupGuessed = _equipmentGuessed = _trackingGuessed = false;
      });

  String? _validateName(String? v) {
    final required = Validators.required(v, tr('Name'));
    if (required != null) return required;
    final name = v!.trim();
    if (LibraryStore.tooLong(name)) return tr('Names can be up to {0} characters.', [LibraryStore.maxNameLength]);
    final clash = context.read<LibraryStore>().customNamed(name);
    if (clash == null) return null;
    // Hidden, so the search never showed it: the way back is under the field.
    if (clash.isArchived) return tr('You hid {0}.', [clash.displayName]);
    return tr('You already have an exercise called {0}.', [clash.displayName]);
  }

  /// The lifter's hidden exercise of the name, shown again and handed back
  /// as if just made.
  Future<void> _showAgain(Exercise hidden) async {
    final nav = Navigator.of(context);
    try {
      await context.read<LibraryStore>().setHidden(hidden.id, false);
      nav.pop(hidden);
    } catch (e) {
      debugPrint('Show exercise again: $e');
      if (mounted) setState(() => _error = tr('Couldn\'t create the exercise. Try again.'));
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    // A name typed just now, its guess still waiting.
    if (_name.text.trim() != _guessedFor) {
      _guessing?.cancel();
      setState(_guess);
    }
    if (!_form.currentState!.validate()) return;
    final store = context.read<LibraryStore>();
    final nav = Navigator.of(context);
    final name = _name.text.trim();
    // As Edit asks (logging.md §13.1): allowed, but the two will look alike.
    final same = store.libraryNamed(name);
    if (same != null && _libraryNameAccepted != name) {
      final ok = await confirmDialog(
        context,
        title: tr('The library has a {0}', [same.displayName]),
        message: tr('Yours and the library\'s will look the same in the exercise picker. Use the name anyway?'),
        confirmLabel: tr('Use it'),
        destructive: false,
      );
      if (!ok || !mounted) return;
      _libraryNameAccepted = name;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final e = await store.addCustom(
        name: name,
        muscleGroup: _group!,
        equipmentType: _equipment,
        tracking: _tracking,
        mainMuscle: _main,
        isUnilateral: _unilateral && _tracking != ExerciseTracking.cardio,
      );
      nav.pop(e);
    } on DuplicateExerciseNameException catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = tr('You already have an exercise called {0}.', [e.existing.displayName]);
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = tr('Couldn\'t create the exercise. Try again.');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final hidden = context.read<LibraryStore>().customNamed(_name.text);
    final like = _like;
    return SingleChildScrollView(
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('New exercise'), style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: AppSpacing.lg),
            // No Done-to-save, as Edit has: the fields below may still be
            // guesses or unchosen.
            TextFormField(
              controller: _name,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              inputFormatters: [LengthLimitingTextInputFormatter(LibraryStore.maxNameLength)],
              // The clashing name in full, at large text too.
              decoration: InputDecoration(labelText: tr('Name'), errorMaxLines: 3),
              validator: _validateName,
            ),
            if (hidden != null && hidden.isArchived)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: AdaptiveTextButton(label: tr('Show it again'), onPressed: () => _showAgain(hidden)),
              ),
            if (like != null &&
                (like.muscleGroup != _group || like.equipmentType != _equipment || like.tracking != _tracking))
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: AdaptiveTextButton(
                  label: tr('Set up like {0} ({1} · {2} · {3})',
                      [like.displayName, like.displayMuscle, like.displayEquipment, like.tracking.label]),
                  onPressed: () => _setUpLike(like),
                ),
              ),
            const SizedBox(height: AppSpacing.md),
            DropdownButtonFormField<String>(
              initialValue: _group,
              dropdownColor: Color.alphaBlend(p.glassFillStrong, p.base),
              // The hint is wider than a group's name: it ellipsizes at
              // large text rather than overflowing.
              isExpanded: true,
              hint: Text(tr('Pick a muscle group'), overflow: TextOverflow.ellipsis),
              decoration: InputDecoration(
                labelText: tr('Muscle group'),
                helperText: _groupGuessed || _equipmentGuessed || _trackingGuessed ? tr('Guessed from the name') : null,
                helperMaxLines: 2,
              ),
              items: [
                for (final g in MuscleGroups.all) DropdownMenuItem(value: g, child: Text(trMuscle(g))),
              ],
              // What [_save]'s last guess filled, before the field rebuilds.
              validator: (_) => _group == null ? tr('Pick a muscle group') : null,
              onChanged: (v) => setState(() {
                _group = v;
                _groupPicked = true;
                _groupGuessed = false;
              }),
            ),
            const SizedBox(height: AppSpacing.md),
            DropdownButtonFormField<String>(
              initialValue: _equipment,
              dropdownColor: Color.alphaBlend(p.glassFillStrong, p.base),
              decoration: InputDecoration(labelText: tr('Equipment')),
              items: [
                for (final e in EquipmentTypes.all) DropdownMenuItem(value: e, child: Text(tr(e))),
              ],
              onChanged: (v) => setState(() {
                _equipment = v!;
                _equipmentPicked = true;
                _equipmentGuessed = false;
                if (!_trackingPicked) {
                  _tracking = _guessTracking(v);
                  _trackingGuessed = false;
                }
              }),
            ),
            const SizedBox(height: AppSpacing.md),
            TrackingField(
              key: ValueKey(_tracking),
              value: _tracking,
              onChanged: (t) => setState(() {
                _tracking = t;
                _trackingPicked = true;
                _trackingGuessed = false;
              }),
            ),
            const SizedBox(height: AppSpacing.md),
            MainMuscleField(
              value: _main,
              onChanged: (m) => setState(() {
                _main = m;
                // A main muscle says its group (Quads: Legs), unless one was picked.
                final group = m?.bucket.muscleGroup;
                if (!_groupPicked && group != null && MuscleGroups.all.contains(group)) {
                  _group = group;
                  _groupPicked = true;
                  _groupGuessed = false;
                }
              }),
            ),
            if (_tracking != ExerciseTracking.cardio) ...[
              const SizedBox(height: AppSpacing.sm),
              Material(
                type: MaterialType.transparency,
                child: SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('Log each side separately')),
                  subtitle: Text(tr('One arm or leg at a time')),
                  value: _unilateral,
                  onChanged: (v) => setState(() => _unilateral = v),
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: AppSpacing.md),
              InlineError(_error!),
            ],
            const SizedBox(height: AppSpacing.xl),
            PrimaryButton(label: tr('Create exercise'), loading: _saving, onPressed: _save),
          ],
        ),
      ),
    );
  }
}
