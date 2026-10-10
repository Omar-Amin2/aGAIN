import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../theme/app_palette.dart';
import '../utils/app_platform.dart';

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
  static IconData get history => _ios ? CupertinoIcons.calendar : Icons.calendar_month_outlined;
  static IconData get historySelected =>
      _ios ? CupertinoIcons.calendar_today : Icons.calendar_month_rounded;
  static IconData get trends => _ios ? CupertinoIcons.chart_bar_alt_fill : Icons.insights_outlined;
  static IconData get trendsSelected =>
      _ios ? CupertinoIcons.chart_bar_alt_fill : Icons.insights_rounded;

  // Navigation and actions.
  static IconData get back => Icons.adaptive.arrow_back_rounded;
  static IconData get more => Icons.adaptive.more_rounded;
  static IconData get add => _ios ? CupertinoIcons.add : Icons.add_rounded;
  static IconData get delete => _ios ? CupertinoIcons.delete : Icons.delete_outline_rounded;
  static IconData get newFolder =>
      _ios ? CupertinoIcons.folder_badge_plus : Icons.create_new_folder_outlined;

  // Drawer destinations.
  static IconData get photos =>
      _ios ? CupertinoIcons.photo_on_rectangle : Icons.photo_library_outlined;
  static IconData get measures => _ios ? CupertinoIcons.gauge : Icons.monitor_weight_outlined;
  static IconData get compare =>
      _ios ? CupertinoIcons.square_split_2x1 : Icons.compare_outlined;
  static IconData get library => _ios ? CupertinoIcons.book : Icons.menu_book_outlined;
  static IconData get settings => _ios ? CupertinoIcons.settings : Icons.settings_outlined;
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
  })  : isDefaultAction = false,
        _inDialog = false;

  const AdaptiveTextButton.dialogAction({
    super.key,
    required this.label,
    required this.onPressed,
    this.isDefaultAction = false,
    this.isDestructiveAction = false,
  }) : _inDialog = true;

  final String label;
  final VoidCallback? onPressed;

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

/// One choice in [showAdaptiveChooser].
class ChooserOption<T> {
  const ChooserOption({required this.value, required this.label, required this.icon});
  final T value;
  final String label;
  final IconData icon;
}

/// Asks the lifter to pick one of [options] (where a photo comes from, say)
/// and completes with its value, or null if they backed out. A
/// [SimpleDialog] of [SimpleDialogOption]s on Android; on iOS a
/// [CupertinoActionSheet] rising from the bottom, with Cancel apart.
Future<T?> showAdaptiveChooser<T>(
  BuildContext context, {
  required String title,
  required List<ChooserOption<T>> options,
}) {
  if (AppPlatform.isIOS) {
    return showCupertinoModalPopup<T>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: Text(title),
        actions: [
          for (final o in options)
            CupertinoActionSheetAction(
              onPressed: () => Navigator.pop(ctx, o.value),
              child: Text(o.label),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          isDefaultAction: true,
          onPressed: () => Navigator.pop(ctx),
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
        ),
      ),
    );
  }
  return showDialog<T>(
    context: context,
    builder: (ctx) {
      final p = ctx.palette;
      return SimpleDialog(
        title: Text(title),
        children: [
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
                      Expanded(child: Text(o.label, style: const TextStyle(fontSize: 16))),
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
