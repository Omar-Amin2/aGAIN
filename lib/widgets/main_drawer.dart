import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_routes.dart';
import '../config/app_info.dart';
import '../state/history_store.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/units.dart';
import 'adaptive.dart';
import 'common.dart';

/// The places that aren't tabs: the shell's end drawer, opened from the
/// avatar on Home and at the foot of the tablet rail.
///
/// Settings lives here rather than on Home alone, so every tab (and every
/// tablet layout) reaches it. The RPE guide (P3) joins the list with its
/// screen.
class MainDrawer extends StatelessWidget {
  const MainDrawer({super.key, required this.onOpenExercises});

  /// Shows the Routines tab's Exercises page.
  final VoidCallback onOpenExercises;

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
    return Drawer(
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          DrawerHeader(
            margin: const EdgeInsets.only(bottom: AppSpacing.sm),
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
                  workouts == 0 ? 'No workouts yet' : '${plural(workouts, 'workout')} logged',
                  style: context.secondaryText,
                ),
              ],
            ),
          ),
          ListTile(
            leading: Icon(AppIcons.photos),
            title: const Text('Progress photos'),
            onTap: () =>
                _go(context, () => Navigator.of(context).pushNamed(AppRoutes.progressPhotos)),
          ),
          ListTile(
            leading: Icon(AppIcons.library),
            title: const Text('Exercise library'),
            onTap: () => _go(context, onOpenExercises),
          ),
          ListTile(
            leading: Icon(AppIcons.settings),
            title: const Text('Settings'),
            onTap: () => _go(context, () => Navigator.of(context).pushNamed(AppRoutes.settings)),
          ),
          const Divider(indent: AppSpacing.lg, endIndent: AppSpacing.lg),
          ListTile(
            leading: Icon(AppIcons.about),
            title: const Text('About & licences'),
            subtitle: const Text('Credits and open-source licences'),
            onTap: () => _go(context, () => _showAbout(context)),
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
