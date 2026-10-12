import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_routes.dart';
import '../config/app_info.dart';
import '../models/experience_level.dart';
import '../state/history_store.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/units.dart';
import 'pro_gate.dart';
import 'adaptive.dart';
import 'common.dart';
import 'effort_picker.dart';
import '../l10n/l10n.dart';

/// The places that aren't tabs: the shell's end drawer, opened from the
/// avatar on Home and at the foot of the tablet rail.
///
/// Settings lives here rather than on Home alone, so every tab (and every
/// tablet layout) reaches it. The effort guide (P3's `rpe_guide.dart`) is
/// the workout's ⓘ sheet, in the scale Settings rates in (RPE when off),
/// so it can be read before a workout too.
class MainDrawer extends StatelessWidget {
  const MainDrawer({super.key, required this.onOpenExercises});

  /// Shows the Routines tab's Exercises page.
  final VoidCallback onOpenExercises;

  /// Opens a page in the browser (or the mail app); `url_launcher` unless a
  /// test says otherwise. Returns whether it opened.
  @visibleForTesting
  static Future<bool> Function(Uri url) openUrl =
      (u) => launchUrl(u, mode: LaunchMode.externalApplication);

  /// "Send feedback": the feedback form ([AppInfo.feedbackUrl]), or a
  /// snackbar when it can't open.
  static Future<void> sendFeedback(ScaffoldMessengerState messenger, Uri url) async {
    var opened = false;
    try {
      opened = await openUrl(url);
    } catch (e) {
      debugPrint('Feedback link: $e');
    }
    if (!opened) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
            content: Text(tr('Couldn\'t open the feedback form. Check your connection and try again.'))));
    }
  }

  /// Closes the drawer, then does [then].
  void _go(BuildContext context, VoidCallback then) {
    Navigator.of(context).pop();
    then();
  }

  void _showAbout(BuildContext context) {
    AppInfo.registerLicenses();
    showAboutDialog(
      context: context,
      applicationName: AppInfo.name,
      applicationIcon: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadii.sm),
        child: Image.asset('assets/images/app_mark.png', width: 48, height: 48, excludeFromSemantics: true),
      ),
      children: [
        const SizedBox(height: AppSpacing.md),
        Text(AppInfo.exerciseDataCredit, style: context.secondaryText),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final name = context.select<SettingsController, String>((s) => s.displayName);
    final workouts = context.select<HistoryStore, int>((h) => h.sessions.length);
    final chosen = context.select<SettingsController, EffortScale>((s) => s.effortScale);
    final scale = chosen == EffortScale.off ? EffortScale.rpe : chosen;
    return Drawer(
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          // DrawerHeader's look, but not its fixed 160 dp: the name and the
          // count grow with the text (up to 200%, P3's clamp).
          Container(
            margin: const EdgeInsets.only(bottom: AppSpacing.sm),
            padding: EdgeInsets.fromLTRB(
                AppSpacing.lg, AppSpacing.lg + MediaQuery.paddingOf(context).top, AppSpacing.lg, AppSpacing.sm),
            constraints: BoxConstraints(minHeight: 160 + MediaQuery.paddingOf(context).top),
            decoration: BoxDecoration(border: Border(bottom: Divider.createBorderSide(context))),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                ExcludeSemantics(child: UserAvatar(name: name, size: 56)),
                const SizedBox(height: AppSpacing.md),
                Text(
                  name.isEmpty ? AppInfo.name : name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.title(26, color: p.textPrimary),
                ),
                Text(
                  workouts == 0 ? tr('No workouts yet') : '${plural(workouts, 'workout')} logged',
                  style: context.secondaryText,
                ),
              ],
            ),
          ),
          ListTile(
            leading: Icon(AppIcons.photos),
            title: Text(tr('Progress photos')),
            subtitle: const Align(alignment: AlignmentDirectional.centerStart, child: EarlyAccessBadge()),
            onTap: () =>
                _go(context, () => Navigator.of(context).pushNamed(AppRoutes.progressPhotos)),
          ),
          // Body weight and the tape measurements (logging.md §16.2).
          ListTile(
            leading: Icon(AppIcons.measures),
            title: Text(tr('Measures')),
            onTap: () => _go(context, () => Navigator.of(context).pushNamed(AppRoutes.body)),
          ),
          ListTile(
            leading: Icon(AppIcons.library),
            title: Text(tr('Exercises')),
            onTap: () => _go(context, onOpenExercises),
          ),
          ListTile(
            leading: Icon(AppIcons.effortGuide),
            title: Text(switch (scale) {
              EffortScale.rir => tr('RIR guide'),
              EffortScale.simple => tr('Effort guide'),
              _ => tr('RPE guide'),
            }),
            onTap: () => _go(context, () => showEffortGuide(context, scale)),
          ),
          ListTile(
            leading: Icon(AppIcons.settings),
            title: Text(tr('Settings')),
            onTap: () => _go(context, () => Navigator.of(context).pushNamed(AppRoutes.settings)),
          ),
          const Divider(indent: AppSpacing.lg, endIndent: AppSpacing.lg),
          ListTile(
            leading: Icon(AppIcons.about),
            title: Text(tr('About & licences')),
            subtitle: Text(tr('Credits and open-source licences')),
            onTap: () => _go(context, () => _showAbout(context)),
          ),
          if (AppInfo.feedbackUrl case final url?)
            ListTile(
              leading: Icon(AppIcons.feedback),
              title: Text(tr('Send feedback')),
              subtitle: Text(tr('What works, what doesn\'t, what\'s missing')),
              onTap: () {
                final messenger = ScaffoldMessenger.of(context);
                _go(context, () => sendFeedback(messenger, url));
              },
            ),
        ],
      ),
    );
  }
}

/// The lifter's avatar as the button that opens the [MainDrawer]. It must
/// sit below the shell's `Scaffold`.
class MenuAvatarButton extends StatelessWidget {
  const MenuAvatarButton({super.key, this.size = 44});

  final double size;

  @override
  Widget build(BuildContext context) {
    final name = context.select<SettingsController, String>((s) => s.displayName);
    return IconButton(
      tooltip: MaterialLocalizations.of(context).openAppDrawerTooltip,
      onPressed: () => Scaffold.of(context).openEndDrawer(),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      icon: ExcludeSemantics(child: UserAvatar(name: name, size: size)),
    );
  }
}
