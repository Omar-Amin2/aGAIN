import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../app_routes.dart';
import '../models/exercise.dart';
import '../theme/app_theme.dart';
import '../widgets/adaptive.dart';
import '../widgets/buttons.dart';
import '../widgets/custom_exercise_actions.dart' show ExerciseHolder, ExerciseHolderScope;
import '../widgets/glass.dart';
import 'exercise_library_view.dart';
import '../l10n/l10n.dart';

/// Opens the exercise library to browse (the Programs header's Exercises,
/// owner, 5 Dec: the library is no longer a tab): a tap opens an
/// exercise's details, its "+" makes a new one.
Future<void> openExerciseLibrary(BuildContext context) =>
    Navigator.of(context).pushNamed<void>(AppRoutes.library);

/// Opens the library to pick exercises (the named route [AppRoutes.library]
/// in pick mode) and completes with the ones picked, or null if the lifter
/// backed out. [alreadyAdded] are shown but can't be picked ("Replace
/// exercise": never one already in the workout). [added] are marked
/// "Added" and can be picked again (the workout's and the builder's Add
/// exercise: the same exercise twice, P7).
/// [holder] is the screen picking (the routine builder or a workout), which
/// keeps exercise ids: a details sheet opened from the picker leaves out
/// Merge and Delete.
///
/// With [single] one exercise is picked (a tap on another picks that one
/// instead), under [title], and the button reads "[action] Hack Squat"
/// ("Replace exercise" passes "Replace with").
Future<List<Exercise>?> pickExercises(
  BuildContext context, {
  Set<String> alreadyAdded = const {},
  Set<String> added = const {},
  ExerciseHolder holder = ExerciseHolder.workout,
  bool single = false,
  String? title,
  String? action,
}) async {
  // A route from `MaterialApp.routes` returns `dynamic`, so the list is
  // typed here rather than through `pushNamed<List<Exercise>>`.
  final picked = await Navigator.of(context).pushNamed(
    AppRoutes.library,
    arguments: {
      'pickMode': true,
      'alreadyAdded': alreadyAdded,
      'added': added,
      'holder': holder,
      if (single) 'single': true,
      'title': ?title,
      'action': ?action,
    },
  );
  return (picked as List<Object?>?)?.cast<Exercise>();
}

/// Screen 6: the exercise library as its own page.
///
/// In [pickMode] the user multi-selects exercises and the screen pops with
/// a `List<Exercise>`; otherwise tapping an exercise opens its details:
/// the library to browse, from the Programs header ([openExerciseLibrary]).
class ExerciseLibraryScreen extends StatefulWidget {
  const ExerciseLibraryScreen({
    super.key,
    this.pickMode = false,
    this.alreadyAdded = const {},
    this.added = const {},
    this.holder,
    this.single = false,
    this.title,
    this.action,
  });

  final bool pickMode;
  final Set<String> alreadyAdded;

  /// In [pickMode], exercises already in the routine or workout that can
  /// be added again: marked "Added".
  final Set<String> added;

  /// In [pickMode], one exercise at a time ([pickExercises]' `single`).
  final bool single;

  /// The app bar's title in [pickMode] ("Add exercises" without one).
  final String? title;

  /// In [single] pick mode, what the button does with the exercise picked
  /// ("Replace with"); "Use" without one.
  final String? action;

  /// The screen that opened the picker, which holds exercise ids until it
  /// is done. Every picker has one, so in [pickMode] it is a workout unless
  /// said otherwise (the workout screen pushes the picker directly).
  final ExerciseHolder? holder;

  /// The app bar's New exercise ("Create" in [pickMode]).
  static const createKey = ValueKey('library-create');

  @override
  State<ExerciseLibraryScreen> createState() => _ExerciseLibraryScreenState();
}

/// What backing out of the picker with picks does ([_ExerciseLibraryScreenState._askBeforeLeaving]).
enum _Leave { stay, discard, add }

class _ExerciseLibraryScreenState extends State<ExerciseLibraryScreen> {
  final _view = GlobalKey<ExerciseLibraryViewState>();
  final List<Exercise> _selected = [];

  void _toggle(Exercise e) {
    setState(() {
      final i = _selected.indexWhere((x) => x.id == e.id);
      if (i >= 0) {
        _selected.removeAt(i);
      } else {
        // One at a time: another tap picks that one instead.
        if (widget.single) _selected.clear();
        _selected.add(e);
      }
    });
  }

  String get _pickLabel {
    if (widget.single) {
      final name = _selected.isEmpty ? null : _selected.single.displayName;
      if (name == null) return tr('Select an exercise');
      return widget.action == null ? tr('Use {0}', [name]) : '${widget.action} $name';
    }
    return _selected.isEmpty
        ? tr('Select exercises')
        : tr('Add {0} exercise{1}', [_selected.length, _selected.length == 1 ? '' : 's']);
  }

  /// Back with exercises picked: add them, drop them, or stay. Nothing
  /// else could bring the picks back (each one a search again), so it asks,
  /// as the routine builder does before dropping its changes. Three
  /// choices, since an iOS alert has no tap outside to stay; a dialog
  /// closed some other way stays too.
  Future<void> _askBeforeLeaving() async {
    final picks = plural(_selected.length, 'exercise');
    List<Widget> actions(BuildContext ctx) => [
          AdaptiveTextButton.dialogAction(
            label: tr('Keep picking'),
            onPressed: () => Navigator.pop(ctx, _Leave.stay),
          ),
          AdaptiveTextButton.dialogAction(
            // Not "Discard": its Arabic, إلغاء, reads as Cancel, which here
            // would be Keep picking.
            label: tr('Discard picks'),
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(ctx, _Leave.discard),
          ),
          AdaptiveTextButton.dialogAction(
            label: tr('Add {0}', [picks]),
            isDefaultAction: true,
            onPressed: () => Navigator.pop(ctx, _Leave.add),
          ),
        ];
    final title = Text(tr('Add {0}?', [picks]));
    final message = Text(tr('Going back now discards your picks.'));
    final choice = AppPlatform.isIOS
        ? await showCupertinoDialog<_Leave>(
            context: context,
            builder: (ctx) => CupertinoAlertDialog(title: title, content: message, actions: actions(ctx)),
          )
        : await showDialog<_Leave>(
            context: context,
            builder: (ctx) => AlertDialog(title: title, content: message, actions: actions(ctx)),
          );
    if (!mounted) return;
    switch (choice) {
      // Null, as backing out with nothing picked: [pickExercises]' "backed out".
      case _Leave.discard:
        Navigator.of(context).pop();
      case _Leave.add:
        Navigator.of(context).pop(List<Exercise>.of(_selected));
      case _Leave.stay || null:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final holder = widget.holder ?? (widget.pickMode ? ExerciseHolder.workout : null);
    final screen = PopScope(
      // One at a time (Replace) is a tap to pick again, so back just goes.
      // While picks hold it, iOS's edge swipe doesn't start; the back
      // button asks.
      canPop: !widget.pickMode || widget.single || _selected.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _askBeforeLeaving();
      },
      child: _screen(context),
    );
    return holder == null ? screen : ExerciseHolderScope(holder: holder, child: screen);
  }

  Widget _screen(BuildContext context) {
    // The keyboard up (a search being typed): no disabled "Select
    // exercises" riding above it, so the results get its 74 dp, as the
    // app's other bottom bars hide while typing. A pick brings the button
    // back, with less room around it.
    final typing = MediaQuery.viewInsetsOf(context).bottom > 0;
    return GlassScaffold(
      appBar: AppBar(
        title: Text(widget.pickMode ? widget.title ?? tr('Add exercises') : tr('Exercises')),
        actions: [
          // Picking, a word: the + that opened the picker (the routine
          // builder's "Add exercises") sits in this same corner, and a +
          // here would read as adding the picks. "Create", as the picker's
          // no-match button and the form's submit say.
          if (widget.pickMode)
            AdaptiveTextButton(
              key: ExerciseLibraryScreen.createKey,
              label: tr('Create'),
              semanticsLabel: tr('Create a new exercise'),
              onPressed: () => _view.currentState?.createCustom(),
            )
          else
            IconButton(
              key: ExerciseLibraryScreen.createKey,
              icon: Icon(AppIcons.add),
              tooltip: tr('New exercise'),
              onPressed: () => _view.currentState?.createCustom(),
            ),
          const SizedBox(width: AppSpacing.xs),
        ],
      ),
      body: ExerciseLibraryView(
        key: _view,
        // Browsing, the route's own: iOS's tap on the status bar scrolls
        // the library to its top, as it did on the Exercises tab (F18).
        scrollController: widget.pickMode ? null : PrimaryScrollController.maybeOf(context),
        pickMode: widget.pickMode,
        alreadyAdded: widget.alreadyAdded,
        added: widget.added,
        selected: {for (final e in _selected) e.id},
        onToggle: _toggle,
        // A new exercise in pick mode is picked, ready to add; one shown
        // again from hidden is too, unless it can't be picked.
        onCreated: widget.pickMode
            ? (e) => setState(() {
                  if (widget.alreadyAdded.contains(e.id) || _selected.any((x) => x.id == e.id)) return;
                  if (widget.single) _selected.clear();
                  _selected.add(e);
                })
            : null,
      ),
      bottom: widget.pickMode && !(typing && _selected.isEmpty)
          ? Padding(
              padding: typing
                  ? const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.xs, AppSpacing.lg, AppSpacing.xs)
                  : const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.md),
              child: PrimaryButton(
                label: _pickLabel,
                icon: Icons.check_rounded,
                onPressed: _selected.isEmpty
                    ? null
                    : () => Navigator.of(context).pop(List<Exercise>.of(_selected)),
              ),
            )
          : null,
    );
  }
}
