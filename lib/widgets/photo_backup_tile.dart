import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../screens/settings_screen.dart';
import '../services/upsell_policy.dart';
import 'pro_gate.dart';
import '../services/cloud/photo_backup.dart';
import '../state/photo_backup_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'common.dart';
import 'glass.dart';
import '../l10n/l10n.dart';

/// The app's [PhotoBackupController], or null where there is none (a test
/// that doesn't set one up, or a narrow tree).
PhotoBackupController? maybePhotoBackup(BuildContext context, {bool listen = true}) {
  try {
    return Provider.of<PhotoBackupController?>(context, listen: listen);
  } on ProviderNotFoundException {
    return null;
  }
}

/// Progress-photo backup's switch (Pro, audit C1): on the progress photos
/// screen, above the grid ([PhotoBackupTile.new]), and in Back up & sync
/// ([PhotoBackupTile.panel]). Shows nothing without a
/// [PhotoBackupController] (tests that don't set one up).
///
/// Off by default, and said so in one line: these are body photos. Turning
/// it on without Back up & sync opens it; without Pro (once Pro is on sale)
/// opens Pro; otherwise asks once, naming what goes where. Turning it off
/// asks too, since the copies in the account are deleted.
class PhotoBackupTile extends StatelessWidget {
  const PhotoBackupTile({super.key}) : _panel = false, _embedded = false;

  /// In a glass panel of its own (Back up & sync).
  const PhotoBackupTile.panel({super.key}) : _panel = true, _embedded = false;

  /// Embedded inside an existing Cloud backup glass panel (Backup & data).
  const PhotoBackupTile.embedded({super.key}) : _panel = false, _embedded = true;

  final bool _panel;
  final bool _embedded;

  @override
  Widget build(BuildContext context) {
    final backup = maybePhotoBackup(context);
    if (backup == null) return const SizedBox.shrink();
    final p = context.palette;
    final locked = !backup.on && backup.backupOn && !backup.proUsable;
    final flat = _panel || _embedded;
    final tile = Material(
      type: MaterialType.transparency,
      child: SwitchListTile.adaptive(
        contentPadding: flat ? EdgeInsets.zero : const EdgeInsetsDirectional.only(start: AppSpacing.xs),
        activeTrackColor: p.success,
        secondary: flat ? null : Icon(Icons.cloud_upload_outlined, color: p.textSecondary),
        value: backup.on,
        onChanged: (v) => togglePhotoBackup(context, v),
        title: Text(
          locked ? tr('{0} · Pro', [tr('Back up progress photos')]) : tr('Back up progress photos'),
          style: _embedded ? const TextStyle(fontWeight: FontWeight.w600, fontSize: 15.5) : null,
        ),
        subtitle: Text(photoBackupLine(backup), style: TextStyle(color: p.textSecondary, fontSize: 13)),
      ),
    );
    return _panel ? GlassPanel(child: tile) : tile;
  }
}

/// The switch's line: what it does while off, where things stand while on.
String photoBackupLine(PhotoBackupController backup) {
  if (!backup.on) {
    if (!backup.backupOn) return tr('Off. Needs Back up & sync. Body photos stay on this phone unless you turn this on.');
    return tr('Off. Body photos stay on this phone unless you turn this on.');
  }
  final waiting = backup.waiting;
  final down = backup.toDownload;
  if (waiting > 0 && !backup.proUsable) {
    return tr('New photos stay on this phone without Pro. Your account keeps {0}.',
        [plural(backup.backedUp, 'photo')]);
  }
  if (down > 0) return tr('On. Downloading {0} from your account.', [plural(down, 'photo')]);
  if (waiting > 0) {
    return backup.lastOutcome == PhotoBackupOutcome.offline
        ? tr('On. {0} waiting for the network.', [plural(waiting, 'photo')])
        : tr('On. {0} waiting to upload.', [plural(waiting, 'photo')]);
  }
  final refused = backup.refused;
  if (refused > 0) {
    return tr('On. {0} can\'t be backed up: 10 MB or more, or not a photo.', [plural(refused, 'photo')]);
  }
  return tr('On. Kept in your account in the EU; only you can see them.');
}

/// The switch moved to [on]: opens what it needs first, asks, then sets it.
Future<void> togglePhotoBackup(BuildContext context, bool on) async {
  final backup = maybePhotoBackup(context, listen: false);
  if (backup == null) return;
  if (on) {
    if (!backup.backupOn) return SettingsScreen.openGroup(context, SettingsGroup.data);
    if (!backup.proUsable) return ProGate.open(context, from: UpsellPlace.measures);
    final ok = await confirmDialog(
      context,
      title: tr('Back up progress photos?'),
      message: tr('Your progress photos are copied to your account, kept by Google Firebase in the EU, where only you can see them. New photos follow. Turning this off deletes the copies.'),
      confirmLabel: tr('Back up photos'),
      destructive: false,
    );
    if (!ok || !context.mounted) return;
    await backup.setOn(true);
    if (context.mounted) showSnack(context, tr('Photo backup is on. Photos upload in the background.'));
  } else {
    final ok = await confirmDialog(
      context,
      title: tr('Stop backing up photos?'),
      message: tr('The copies in your account are deleted, for every phone you sign in on. The photos on your phones stay.'),
      confirmLabel: tr('Turn off and delete'),
    );
    if (!ok || !context.mounted) return;
    await backup.setOn(false);
    if (context.mounted) showSnack(context, tr('Photo backup is off. The copies in your account are being deleted.'));
  }
}

/// Stands in for a photo whose image is in the account and on its way to
/// this phone (a new phone, a restore): photo backup downloads it.
class PhotoDownloading extends StatelessWidget {
  const PhotoDownloading({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ColoredBox(
      color: p.glassFillStrong,
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xs),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.cloud_download_outlined, color: p.textSecondary),
                const SizedBox(height: AppSpacing.xs),
                Text(tr('In your backup'),
                    textAlign: TextAlign.center, style: TextStyle(color: p.textSecondary, fontSize: 12)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
