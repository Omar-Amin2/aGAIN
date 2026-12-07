import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../theme/app_palette.dart';
import '../utils/app_platform.dart';
import 'glass_sheet.dart';

export '../utils/app_platform.dart';

/// Icons that follow the platform: SF-style [CupertinoIcons] on iOS,
/// Material's rounded set elsewhere. Back and overflow glyphs use
/// [Icons.adaptive] (‹ and ⋯ on iOS, ← and ⋮ on Android).
abstract final class AppIcons {
  static bool get _ios => AppPlatform.isIOS;

  // Tabs.
  static IconData get home => _ios ? CupertinoIcons.house : Icons.home_outlined;
  static IconData get homeSelected => _ios ? CupertinoIcons.house_fill : Icons.home_rounded;
  static IconData get routines => _ios ? CupertinoIcons.list_bullet : Icons.list_alt_outlined;
  static IconData get routinesSelected =>
      _ios ? CupertinoIcons.list_bullet : Icons.list_alt_rounded;

  /// The exercise library, as [library] (its book) with a filled glyph.
  static IconData get exercises => library;
  static IconData get exercisesSelected => _ios ? CupertinoIcons.book_fill : Icons.menu_book_rounded;
  static IconData get history => _ios ? CupertinoIcons.calendar : Icons.calendar_month_outlined;
  static IconData get historySelected =>
      _ios ? CupertinoIcons.calendar_today : Icons.calendar_month_rounded;
  static IconData get trends => _ios ? CupertinoIcons.chart_bar_alt_fill : Icons.insights_outlined;
  static IconData get trendsSelected =>
      _ios ? CupertinoIcons.chart_bar_alt_fill : Icons.insights_rounded;

  static IconData get clients => _ios ? CupertinoIcons.person_2 : Icons.people_outline_rounded;
  static IconData get clientsSelected => _ios ? CupertinoIcons.person_2_fill : Icons.people_rounded;

  // Navigation and actions.
  static IconData get back => Icons.adaptive.arrow_back_rounded;
  static IconData get more => Icons.adaptive.more_rounded;
  static IconData get add => _ios ? CupertinoIcons.add : Icons.add_rounded;
  static IconData get delete => _ios ? CupertinoIcons.delete : Icons.delete_outline_rounded;
  static IconData get newFolder =>
      _ios ? CupertinoIcons.folder_badge_plus : Icons.create_new_folder_outlined;
  static IconData get newRoutine => _ios ? CupertinoIcons.square_list : Icons.post_add_rounded;

  /// A program: routines done in turn.
  static IconData get program => _ios ? CupertinoIcons.arrow_2_circlepath : Icons.repeat_rounded;

  /// A ready-made program (the starter plans).
  static IconData get starterPlan => _ios ? CupertinoIcons.square_stack_3d_up : Icons.view_list_rounded;

  /// A routine someone sent (a message or a `.wtroutine` file).
  static IconData get sharedRoutine => _ios ? CupertinoIcons.tray_arrow_down : Icons.playlist_add_rounded;
  static IconData get askAi => _ios ? CupertinoIcons.sparkles : Icons.auto_awesome_rounded;

  // Drawer destinations.
  static IconData get photos =>
      _ios ? CupertinoIcons.photo_on_rectangle : Icons.photo_library_outlined;
  static IconData get measures => _ios ? CupertinoIcons.gauge : Icons.monitor_weight_outlined;
  static IconData get compare =>
      _ios ? CupertinoIcons.square_split_2x1 : Icons.compare_outlined;
  static IconData get library => _ios ? CupertinoIcons.book : Icons.menu_book_outlined;
  static IconData get settings => _ios ? CupertinoIcons.gear_solid : Icons.settings_rounded;
  static IconData get effortGuide => _ios ? CupertinoIcons.speedometer : Icons.speed_rounded;
  static IconData get about => _ios ? CupertinoIcons.info_circle : Icons.info_outline_rounded;
  static IconData get feedback =>
      _ios ? CupertinoIcons.chat_bubble_text : Icons.feedback_outlined;

  // Photo sources.
  static IconData get camera => _ios ? CupertinoIcons.camera : Icons.photo_camera_outlined;
  static IconData get gallery => _ios ? CupertinoIcons.photo : Icons.photo_library_outlined;
  static IconData get addPhoto => _ios ? CupertinoIcons.camera : Icons.add_a_photo_outlined;

  // Theme mode.
  static IconData get systemMode =>
      _ios ? CupertinoIcons.circle_lefthalf_fill : Icons.brightness_auto_outlined;
  static IconData get lightMode => _ios ? CupertinoIcons.sun_max : Icons.light_mode_outlined;
  static IconData get darkMode => _ios ? CupertinoIcons.moon : Icons.dark_mode_outlined;
}

/// A text-only action in the platform's style: a [CupertinoButton] on iOS,
/// a [TextButton] elsewhere. Both take the accent text colour from the
/// theme.
///
/// [AdaptiveTextButton.dialogAction] is the same for a dialog's action
/// row: a [CupertinoDialogAction] for a `CupertinoAlertDialog`, and a
/// muted Cancel next to a bold confirm on Android.
class AdaptiveTextButton extends StatelessWidget {
  const AdaptiveTextButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.isDestructiveAction = false,
    this.semanticsLabel,
  })  : isDefaultAction = false,
        _inDialog = false;

  const AdaptiveTextButton.dialogAction({
    super.key,
    required this.label,
    required this.onPressed,
    this.isDefaultAction = false,
    this.isDestructiveAction = false,
  })  : semanticsLabel = null,
        _inDialog = true;

  final String label;
  final VoidCallback? onPressed;

  /// What a screen reader says instead of [label], when the word alone is
  /// too short to name the action; it should contain [label] (WCAG 2.5.3).
  final String? semanticsLabel;

  /// The action the dialog is for: bold.
  final bool isDefaultAction;

  /// Deletes or discards: danger text.
  final bool isDestructiveAction;

  final bool _inDialog;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    if (AppPlatform.isIOS) {
      if (_inDialog) {
        return CupertinoDialogAction(
          isDefaultAction: isDefaultAction,
          isDestructiveAction: isDestructiveAction,
          onPressed: onPressed,
          child: Text(label),
        );
      }
      return CupertinoButton(
        onPressed: onPressed,
        child: Text(
          label,
          semanticsLabel: semanticsLabel,
          style: TextStyle(
            color: isDestructiveAction ? p.dangerText : null,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    }
    final emphasized = isDefaultAction || isDestructiveAction;
    // In a dialog, the action that only closes it steps back.
    final color = isDestructiveAction
        ? p.dangerText
        : (_inDialog && !isDefaultAction)
            ? p.textSecondary
            : null;
    return TextButton(
      onPressed: onPressed,
      child: Text(
        label,
        semanticsLabel: semanticsLabel,
        style: TextStyle(
          color: color,
          fontWeight: _inDialog
              ? (emphasized ? FontWeight.w700 : FontWeight.w500)
              : FontWeight.w600,
        ),
      ),
    );
  }
}

/// One choice in [showAdaptiveChooser]: its label and, when two choices
/// need telling apart, a [detail] line under it that says what it makes.
class ChooserOption<T> {
  const ChooserOption({required this.value, required this.label, required this.icon, this.detail});
  final T value;
  final String label;
  final IconData icon;
  final String? detail;

  /// What a screen reader says for the row: the label, then the detail.
  String get spoken => detail == null ? label : '$label. $detail';
}

/// Asks the lifter to pick one of [options] (where a photo comes from, say)
/// and completes with its value, or null if they backed out. A
/// [SimpleDialog] of [SimpleDialogOption]s on Android; on iOS a sheet
/// rising from the bottom ([ChooserSheet]), which has the X every bottom
/// sheet has (owner feedback, UX round 1: "there should be an x to close
/// any bottom sheet"), where iOS's own action sheet had only Cancel.
/// [message] is a line under the title that tells the options apart.
///
/// [sheet] makes it the sheet on Android too: a menu of things to make
/// (the Routines page's Create, owner feedback, UX round 2), where each row
/// has its own line, reads as a list rising from the floating button that
/// opened it (Google Drive's New), not as a question.
Future<T?> showAdaptiveChooser<T>(
  BuildContext context, {
  required String title,
  required List<ChooserOption<T>> options,
  String? message,
  bool sheet = false,
}) {
  if (sheet || AppPlatform.isIOS) {
    return showGlassSheet<T>(
      context,
      builder: (_) => ChooserSheet<T>(title: title, message: message, options: options),
    );
  }
  return showDialog<T>(
    context: context,
    builder: (ctx) {
      final p = ctx.palette;
      return SimpleDialog(
        title: Text(title),
        children: [
          if (message != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(message, style: TextStyle(color: p.textSecondary)),
            ),
          for (final o in options)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, o.value),
              // 48 dp rows, each read as one button.
              child: MergeSemantics(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Row(
                    children: [
                      Icon(o.icon, color: p.accentText),
                      const SizedBox(width: 16),
                      Expanded(child: _OptionText(option: o, size: 16)),
                    ],
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}

/// [showAdaptiveChooser]'s sheet (iOS, or any platform when asked): the
/// title, the line that tells the options apart, and one 56 dp row per
/// option (its icon, label and detail line, read as one button). The
/// sheet's X, a drag down or a tap above it backs out.
class ChooserSheet<T> extends StatelessWidget {
  const ChooserSheet({super.key, required this.title, required this.options, this.message});

  final String title;
  final String? message;
  final List<ChooserOption<T>> options;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleLarge),
          if (message case final message?) ...[
            const SizedBox(height: 4),
            Text(message, style: TextStyle(color: p.textSecondary)),
          ],
          const SizedBox(height: 8),
          Material(
            type: MaterialType.transparency,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final o in options)
                  Semantics(
                    button: true,
                    label: o.spoken,
                    excludeSemantics: true,
                    onTap: () => Navigator.pop(context, o.value),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => Navigator.pop(context, o.value),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 56),
                        child: Row(
                          children: [
                            Icon(o.icon, color: p.accentText),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Padding(
                                padding: EdgeInsets.symmetric(vertical: o.detail == null ? 12 : 8),
                                child: _OptionText(option: o, size: 17),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A chooser row's label, and its detail line under it in secondary text.
class _OptionText extends StatelessWidget {
  const _OptionText({required this.option, required this.size});

  final ChooserOption<Object?> option;
  final double size;

  @override
  Widget build(BuildContext context) {
    final detail = option.detail;
    if (detail == null) return Text(option.label, style: TextStyle(fontSize: size));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(option.label, style: TextStyle(fontSize: size, fontWeight: FontWeight.w600)),
        const SizedBox(height: 2),
        Text(detail, style: TextStyle(fontSize: 14, color: context.palette.textSecondary)),
      ],
    );
  }
}
