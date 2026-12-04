import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../widgets/adaptive.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass_nav_bar.dart';
import 'exercise_library_view.dart';
import '../l10n/l10n.dart';

/// What the Exercises tab shares with the shell: the library, whose "New
/// exercise" sheet starts from its search and filters.
class ExercisesTabController {
  final library = GlobalKey<ExerciseLibraryViewState>();

  /// Opens the "New exercise" sheet.
  void createNew() => library.currentState?.createCustom();
}

/// The floating "New exercise" button, on the shell while the Exercises tab
/// shows. Android only: iOS has the same action as the "+" in the tab's
/// header. Hidden while the keyboard is up, so it can't cover search
/// results.
class ExercisesFab extends StatelessWidget {
  const ExercisesFab({super.key, required this.controller});

  final ExercisesTabController controller;

  /// Whether this platform shows it.
  static bool get shown => !AppPlatform.isIOS;

  /// Height plus margin: what the list leaves at its end to scroll clear.
  static const clearance = 56.0 + AppSpacing.lg;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.viewInsetsOf(context).bottom > 0) return const SizedBox.shrink();
    return FloatingActionButton.extended(
      onPressed: controller.createNew,
      tooltip: tr('New exercise'),
      icon: Icon(AppIcons.add),
      label: Text(tr('New exercise')),
    );
  }
}

/// The Exercises tab (owner, 4 Dec): the exercise library, which was the
/// Routines tab's second page, under a header of its own. Browsing, a tap
/// opens the exercise's details; its one "+" makes a new exercise (the
/// header's on iOS, the floating [ExercisesFab] on Android).
class ExercisesScreen extends StatefulWidget {
  const ExercisesScreen({super.key, this.controller, this.scrollController});

  /// Shared with the shell; the screen makes its own when it has none.
  final ExercisesTabController? controller;

  /// The list's controller, the shell's for this tab (its re-tap and iOS's
  /// status bar scroll it to the top).
  final ScrollController? scrollController;

  @override
  State<ExercisesScreen> createState() => _ExercisesScreenState();
}

class _ExercisesScreenState extends State<ExercisesScreen> {
  ExercisesTabController? _own;

  ExercisesTabController get _controller => widget.controller ?? (_own ??= ExercisesTabController());

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final listEnd =
        navClearance(context) + (ExercisesFab.shown ? ExercisesFab.clearance : AppSpacing.lg);
    return Column(
      children: [
        ScreenHeader(
          title: tr('Exercises'),
          actions: [
            // The tab's one "+" (Android's is the floating button).
            if (!ExercisesFab.shown)
              GlassIconButton(
                icon: AppIcons.add,
                tooltip: tr('New exercise'),
                onPressed: controller.createNew,
              ),
          ],
        ),
        Expanded(
          child: ExerciseLibraryView(
            key: controller.library,
            bottomPadding: listEnd,
            scrollController: widget.scrollController,
          ),
        ),
      ],
    );
  }
}
