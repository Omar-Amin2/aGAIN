import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../screens/account_screen.dart';
import '../screens/workout_launcher.dart';
import '../services/cloud/sync_models.dart';
import '../state/account_controller.dart';
import '../state/live_workout.dart';
import '../state/sync_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'buttons.dart';
import 'common.dart';
import 'glass.dart';
import 'undo_snack.dart';
import '../l10n/l10n.dart';

/// The app's sync controller, or null where none is provided (a screen
/// pumped on its own in a test).
SyncController? maybeSync(BuildContext context, {bool listen = true}) {
  try {
    return Provider.of<SyncController>(context, listen: listen);
  } on ProviderNotFoundException {
    return null;
  }
}

/// The backup status line (money.md §3.7): Settings' Back up & sync row and
/// the account screen. "Backed up · just now", "12 changes waiting, will
/// back up when online", "Backup paused: sign in again".
String syncStatusLine(SyncController sync, {DateTime? now}) {
  final at = now ?? clock.now();
  final waiting = sync.pending == 0 ? null : tr('{0} waiting', [plural(sync.pending, 'change')]);
  switch (sync.status) {
    case BackupStatus.off:
      return tr('Backup is off');
    case BackupStatus.needsSignIn:
      return tr('Backup paused: sign in again');
    case BackupStatus.needsChoice:
      return tr('Backup paused: choose what happens to this phone\'s workouts');
    case BackupStatus.held:
      return tr('Backup paused for a moment');
    case BackupStatus.syncing:
      final p = sync.progress;
      if (p != null && p.phase == SyncPhase.downloading && sync.firstSyncPending) {
        return tr('Downloading your workouts… {0}', [_count(p.done)]);
      }
      if (p != null && p.phase == SyncPhase.uploading && (p.total ?? 0) > 1) {
        return tr('Backing up {0} of {1}…', [_count(p.done), _count(p.total!)]);
      }
      return tr('Backing up…');
    case BackupStatus.upToDate:
      if (sync.rejected > 0) {
        return tr('{0} couldn\'t back up yet. Check the phone\'s date and time', [plural(sync.rejected, 'change')]);
      }
      if (sync.lastOutcome == SyncOutcome.budgetExhausted && waiting != null) {
        return tr('{0}, the rest backs up tomorrow', [waiting]);
      }
      final last = sync.lastSyncedAt;
      return last == null ? tr('Backing up soon') : tr('Backed up · {0}', [backedUpAgo(last, at)]);
    case BackupStatus.waiting:
      return switch (sync.lastOutcome) {
        SyncOutcome.offline when waiting != null => tr('{0}, will back up when online', [waiting]),
        SyncOutcome.offline => tr('Offline. Backs up when online'),
        SyncOutcome.quotaExceeded => tr('{0}. Backup is busy, trying again soon', [waiting ?? tr('Nothing waiting')]),
        _ => tr('{0}. Backup hit a problem and will try again', [waiting ?? tr('Nothing waiting')]),
      };
  }
}

/// "just now", "5 minutes ago", "3 hours ago", "yesterday", "Oct 2", in
/// the app's language: counted with Arabic's dual and 3-10 plural, and the
/// date without an "on" that would need a key of its own.
String backedUpAgo(DateTime last, DateTime now) {
  final d = now.difference(last);
  if (d < const Duration(minutes: 1)) return tr('just now');
  if (d < const Duration(hours: 1)) return tr('{0} ago', [plural(d.inMinutes, 'minute')]);
  if (d < const Duration(hours: 24) && last.day == now.day) return tr('{0} ago', [plural(d.inHours, 'hour')]);
  final yesterday = DateTime(now.year, now.month, now.day - 1);
  if (!last.isBefore(yesterday)) return tr('yesterday');
  return DateFormat.MMMd().format(last);
}

String _count(int n) => NumberFormat.decimalPattern().format(n);

/// Puts what a sync reports in front of the lifter (money.md §3.6): a
/// snackbar for a routine overwritten from another phone, a workout taken
/// over or deleted there (its screen closes, the minimised one ends), the
/// offer to remove routines that a merge left twice, a newer consent text
/// to review (once), and backup turned off on another phone. Sits under the
/// tabs ([MainShell]), so its navigator is the app's.
class SyncFeedback extends StatefulWidget {
  const SyncFeedback({super.key, required this.child});
  final Widget child;

  @override
  State<SyncFeedback> createState() => _SyncFeedbackState();
}

class _SyncFeedbackState extends State<SyncFeedback> {
  StreamSubscription<SyncNotice>? _sub;
  SyncController? _sync;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final sync = maybeSync(context, listen: false);
    if (identical(sync, _sync)) return;
    _sub?.cancel();
    _sync = sync;
    _sub = sync?.notices.listen(_onNotice);
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _snack(String text, {SnackBarAction? action}) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(text),
        action: action,
        duration: Duration(seconds: action == null ? 4 : 10),
      ));
  }

  void _onNotice(SyncNotice notice) {
    if (!mounted) return;
    switch (notice) {
      case WorkoutMovedNotice(:final sessionId, :final deleted):
        final live = context.read<LiveWorkout?>();
        if (live?.minimised(sessionId) != null) live!.end();
        closeWorkoutScreen(Navigator.of(context), sessionId);
        _snack(deleted
            ? tr('This workout was deleted on another phone.')
            : tr('This workout continued on another phone. Its sets are saved.'));
      case RoutinesUpdatedNotice(:final names):
        _snack(names.length == 1
            ? tr('\'{0}\' was updated from your other phone.', [names.single])
            : tr('{0} were updated from your other phone.', [plural(names.length, 'routine')]));
      case ConsentNeededNotice():
        _snack(
          tr('Backup is paused: we\'ve updated what it covers. Review it to keep backing up.'),
          action: SnackBarAction(label: tr('Review'), onPressed: () => AccountScreen.push(context)),
        );
      case BackupTurnedOffNotice():
        _snack(tr('Backup was turned off on another phone. Your workouts stay on this phone.'));
      case DuplicateRoutinesNotice(:final count):
        final sync = _sync;
        if (sync == null) return;
        _snack(
          count == 1
              ? tr('A routine is here twice after joining your account. Remove the copy?')
              : tr('{0} are here twice after joining your account. Remove the copies?', [plural(count, 'routine')]),
          action: SnackBarAction(
            label: tr('Remove'),
            onPressed: () => removeDuplicatesWithUndo(context, sync),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// What only the lifter can do to resume backup ([SyncController.needsAttention]),
/// for Settings' hub row; null when nothing is asked of them.
String? syncAttentionLine(SyncController sync) {
  if (!sync.needsAttention) return null;
  return switch (sync.status) {
    BackupStatus.needsSignIn => tr('Sign in again to resume backup'),
    BackupStatus.needsChoice => tr('Backup paused: choose what happens to this phone\'s workouts'),
    // Signed in with an older agreement: status is `off` here, so not
    // syncStatusLine's "Backup is off".
    _ => tr('Backup paused: review what it covers'),
  };
}

/// Removes what a merge left there twice ([SyncController.removeDuplicateRoutines]),
/// with Undo (owner, UX round 1: an undo for removing anything).
Future<void> removeDuplicatesWithUndo(BuildContext context, SyncController sync) async {
  final messenger = ScaffoldMessenger.of(context);
  final removed = await sync.removeDuplicateRoutines();
  if (removed.count == 0 && removed.goals.isEmpty) return;
  final what = listAnd([
    if (removed.count > 0) plural(removed.count, 'duplicate routine'),
    if (removed.goals.isNotEmpty) plural(removed.goals.length, 'duplicate goal'),
  ]);
  showUndoSnack(
    messenger,
    removed.count > 0 ? tr('Removed {0}. Their workouts are kept.', [what]) : tr('Removed {0}', [what]),
    undo: () => sync.restoreDuplicates(removed.undo, goals: removed.goals),
    // Sent once Undo has gone: a copy put back after its deletion reached
    // the account would lose to it.
    commit: sync.syncNow,
  );
}

/// What a merge left there twice, while the offer is open; null otherwise.
String? duplicatesLine(SyncController sync) {
  if (!sync.offersDuplicates) return null;
  final n = sync.duplicateCount;
  final goals = sync.duplicateGoalCount;
  final lines = [
    if (n == 1)
      tr('A routine is here twice after joining your account.')
    else if (n > 1)
      tr('{0} are here twice after joining your account.', [plural(n, 'routine')]),
    for (final group in sync.duplicatePrograms())
      tr('{0} is here twice. Removing the copy keeps the one started {1}.',
          [group.first.name, DateFormat.yMMMd().format(group.first.startedAt)]),
    // Onboarding's weekly goal, made again on a new phone (F146).
    if (goals == 1)
      tr('A goal is here twice after joining your account.')
    else if (goals > 1)
      tr('{0} are here twice after joining your account.', [plural(goals, 'goal')]),
  ];
  return lines.isEmpty ? null : lines.join('\n');
}

/// The offer to remove what joining an account left there twice, kept open
/// after its snackbar (which the next snackbar anywhere replaces): on the
/// Routines tab, where the copies are, and on the account screen. Not part
/// of [SyncStatusPanel], a live region that would read its buttons out on
/// every status change.
class DuplicatesPanel extends StatelessWidget {
  const DuplicatesPanel({super.key, this.padding = EdgeInsets.zero});

  /// Around the panel, when it shows.
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final line = context.select<SyncController?, String?>((s) => s == null ? null : duplicatesLine(s));
    if (line == null) return const SizedBox.shrink();
    final p = context.palette;
    final sync = context.read<SyncController>();
    return Padding(
      padding: padding,
      child: GlassPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.copy_all_rounded, color: p.textSecondary, size: 22),
                const SizedBox(width: AppSpacing.md),
                Expanded(child: Text(line, style: TextStyle(color: p.textPrimary, height: 1.35))),
              ],
            ),
            Wrap(
              alignment: WrapAlignment.end,
              children: [
                TextButton(
                  onPressed: sync.dismissDuplicates,
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  child: Text(tr('Keep them'), style: TextStyle(color: p.textSecondary)),
                ),
                TextButton(
                  onPressed: () => removeDuplicatesWithUndo(context, sync),
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  child: Text(tr('Remove copies')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Home's small cloud-off icon: shown only once backup has failed for a day
/// with changes waiting, or has waited a day for the lifter (signed out by
/// itself, the merge-or-erase choice, a newer consent text: money.md §3.7).
/// Opens Back up & sync.
class SyncTroubleButton extends StatelessWidget {
  const SyncTroubleButton({super.key});

  /// The icon's tooltip, or null for no icon. One string per state, so the
  /// button doesn't rebuild on every progress tick.
  static String? _reason(SyncController sync) {
    if (sync.showsPaused) {
      return switch (sync.status) {
        BackupStatus.needsSignIn => tr('Backup paused: sign in again'),
        BackupStatus.needsChoice => syncStatusLine(sync),
        _ => tr('Backup paused: review what it covers'),
      };
    }
    return sync.showsTrouble ? tr('Backup hasn\'t worked for a day') : null;
  }

  @override
  Widget build(BuildContext context) {
    final reason = context.select<SyncController?, String?>((s) => s == null ? null : _reason(s));
    if (reason == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: AppSpacing.sm),
      child: GlassIconButton(
        icon: Icons.cloud_off_rounded,
        tooltip: reason,
        color: context.palette.textSecondary,
        onPressed: () => AccountScreen.push(context),
      ),
    );
  }
}

/// The account screen's backup panel: where backup stands, its progress,
/// "Back up now", and the merge-or-erase choice when this phone's data
/// belongs to another account.
class SyncStatusPanel extends StatelessWidget {
  const SyncStatusPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final sync = context.watch<SyncController>();
    final status = sync.status;
    final p0 = sync.progress;
    final icon = switch (status) {
      BackupStatus.upToDate when sync.rejected == 0 => Icons.cloud_done_outlined,
      BackupStatus.syncing => Icons.cloud_sync_outlined,
      _ => Icons.cloud_off_rounded,
    };
    final detail = switch (status) {
      BackupStatus.upToDate when sync.pending > 0 && sync.rejected == 0 =>
        tr('{0} waiting to go up.', [plural(sync.pending, 'change')]),
      BackupStatus.needsChoice =>
        tr('This phone\'s workouts were backed up to a different account. Choose what happens to them before this account backs up the phone.'),
      BackupStatus.waiting || BackupStatus.upToDate =>
        tr('Your workouts are always saved on this phone first, so nothing waits on the network.'),
      _ => null,
    };
    return Semantics(
      container: true,
      liveRegion: true,
      child: GlassPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, color: status == BackupStatus.upToDate ? p.accent : p.textSecondary, size: 22),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(syncStatusLine(sync), style: const TextStyle(fontWeight: FontWeight.w700)),
                      if (detail != null) ...[
                        const SizedBox(height: 2),
                        Text(detail, style: TextStyle(color: p.textSecondary, height: 1.35)),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            if (status == BackupStatus.syncing) ...[
              const SizedBox(height: AppSpacing.md),
              LinearProgressIndicator(
                value: p0?.phase == SyncPhase.uploading ? p0?.fraction : null,
                minHeight: 4,
                borderRadius: BorderRadius.circular(2),
              ),
            ],
            if (status == BackupStatus.needsChoice)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  onPressed: () => showOwnerChoiceSheet(context),
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  child: Text(tr('Choose')),
                ),
              )
            else if (status == BackupStatus.upToDate || status == BackupStatus.waiting)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  onPressed: sync.syncNow,
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  child: Text(tr('Back up now')),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The first download and upload after the phone joins an account, with
/// their progress (money.md §3.7: "a LinearProgressIndicator sheet"). It
/// closes itself when they are done; Hide leaves them running.
Future<void> showFirstSyncSheet(BuildContext context) => showGlassSheet<void>(
  context,
  builder: (_) => ChangeNotifierProvider<SyncController>.value(
    value: context.read<SyncController>(),
    child: const _FirstSyncSheet(),
  ),
);

class _FirstSyncSheet extends StatefulWidget {
  const _FirstSyncSheet();

  @override
  State<_FirstSyncSheet> createState() => _FirstSyncSheetState();
}

class _FirstSyncSheetState extends State<_FirstSyncSheet> {
  bool _closing = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final sync = context.watch<SyncController>();
    final progress = sync.progress;
    final failed = !sync.isSyncing && sync.firstSyncPending;
    if (!sync.firstSyncPending && !_closing) {
      _closing = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // Unless Hide closed it already.
        if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) Navigator.of(context).pop();
      });
    }
    final uploading = progress?.phase == SyncPhase.uploading;
    final line = failed
        ? tr('Backup can\'t reach your account right now. Your workouts are safe on this phone and back up once you\'re online.')
        : switch (progress) {
            SyncProgress(phase: SyncPhase.downloading, :final done) =>
              tr('Downloading your workouts… {0}', [_count(done)]),
            SyncProgress(phase: SyncPhase.uploading, :final done, :final total) =>
              tr('Backing up {0} of {1} changes…', [_count(done), _count(total ?? done)]),
            _ => tr('Getting your backup ready…'),
          };
    return Semantics(
      liveRegion: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Setting up your backup'), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: AppSpacing.md),
          Text(line, style: TextStyle(color: p.textSecondary, height: 1.35)),
          const SizedBox(height: AppSpacing.lg),
          if (!failed)
            LinearProgressIndicator(
              value: uploading ? progress?.fraction : null,
              minHeight: 6,
              borderRadius: BorderRadius.circular(3),
            ),
          const SizedBox(height: AppSpacing.md),
          Text(
            tr('You can keep using the app meanwhile.'),
            style: TextStyle(color: p.textSecondary, fontSize: 13),
          ),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton(
              onPressed: () => Navigator.of(context).pop(),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              child: Text(failed ? tr('OK') : tr('Hide')),
            ),
          ),
        ],
      ),
    );
  }
}

/// The merge-or-erase choice (money.md §3.8) for a phone whose workouts
/// were backed up to another account than the one signed in: merge them
/// into this account, erase them from the phone and download this account,
/// or decide later (backup stays paused).
Future<void> showOwnerChoiceSheet(BuildContext context) async {
  final sync = context.read<SyncController>();
  final account = context.read<AccountController>();
  final live = context.read<LiveWorkout?>();
  final messenger = ScaffoldMessenger.of(context);
  final pending = await sync.engine.pendingCount();
  if (!context.mounted) return;
  final choice = await showGlassSheet<bool>(
    context,
    builder: (_) => _OwnerChoiceSheet(email: account.user?.email ?? account.user?.label, pending: pending),
  );
  if (choice == null || !context.mounted) return;
  if (choice) {
    final ok = await confirmDialog(
      context,
      title: tr('Erase this phone\'s workouts?'),
      message: tr('Workouts, routines, exercises and goals on this phone are deleted, then this account downloads. Progress photos stay. This can\'t be undone.'),
      confirmLabel: tr('Erase'),
    );
    if (!ok) return;
    live?.end();
  }
  try {
    await sync.resolveOwnerMismatch(eraseThisPhone: choice);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(choice
            ? tr('This phone\'s workouts were erased. Your account is downloading.')
            : tr('This phone\'s workouts are joining your account.')),
      ));
  } catch (e) {
    debugPrint('Owner choice failed: $e');
    messenger.showSnackBar(SnackBar(content: Text(tr('That didn\'t work. Nothing changed; try again.'))));
  }
}

class _OwnerChoiceSheet extends StatelessWidget {
  const _OwnerChoiceSheet({required this.email, required this.pending});
  final String? email;
  final int pending;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final who = email ?? tr('this account');
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('This phone has another account\'s workouts'), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: AppSpacing.md),
          Text(
            tr('They were backed up to a different account. Choose what happens to them before {0} backs up this phone.', [who]),
            style: const TextStyle(height: 1.35),
          ),
          if (pending > 0) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              tr('{0} on this phone never reached that account.', [plural(pending, 'change')]),
              style: TextStyle(color: p.textSecondary, height: 1.35),
            ),
          ],
          const SizedBox(height: AppSpacing.xl),
          PrimaryButton(
            label: tr('Merge them into {0}', [who]),
            icon: Icons.merge_rounded,
            onPressed: () => Navigator.pop(context, false),
          ),
          const SizedBox(height: AppSpacing.md),
          GlassButton(
            label: tr('Erase them from this phone'),
            icon: Icons.delete_outline_rounded,
            color: p.dangerText,
            expand: true,
            onPressed: () => Navigator.pop(context, true),
          ),
          const SizedBox(height: AppSpacing.sm),
          Center(
            child: TextButton(
              onPressed: () => Navigator.pop(context),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              child: Text(tr('Not now'), style: TextStyle(color: p.textSecondary)),
            ),
          ),
          Text(
            tr('Until you choose, this phone doesn\'t back up.'),
            textAlign: TextAlign.center,
            style: TextStyle(color: p.textSecondary, fontSize: 13),
          ),
        ],
      ),
    );
  }
}

/// Watches for the moments the account screen should open a sheet by
/// itself: the first download and upload after joining an account (once per
/// join, while they run), and the merge-or-erase choice (once per screen).
class SyncSheetsWatcher extends StatefulWidget {
  const SyncSheetsWatcher({super.key});

  @override
  State<SyncSheetsWatcher> createState() => _SyncSheetsWatcherState();
}

class _SyncSheetsWatcherState extends State<SyncSheetsWatcher> {
  SyncController? _sync;
  bool _choiceShown = false;
  bool _showing = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final sync = maybeSync(context, listen: false);
    if (identical(sync, _sync)) return;
    _sync?.removeListener(_check);
    _sync = sync;
    sync?.addListener(_check);
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void dispose() {
    _sync?.removeListener(_check);
    super.dispose();
  }

  void _check() {
    final sync = _sync;
    if (sync == null || !mounted || _showing) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
    if (sync.status == BackupStatus.needsChoice && !_choiceShown) {
      _choiceShown = true;
      _open(() => showOwnerChoiceSheet(context));
      return;
    }
    if (sync.firstSyncSheetDue) {
      sync.markFirstSyncSheetShown();
      // Not for a download that is over before the sheet could open.
      _open(() => showFirstSyncSheet(context), stillWanted: () => sync.firstSyncPending);
    }
  }

  void _open(Future<void> Function() sheet, {bool Function()? stillWanted}) {
    _showing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !(stillWanted?.call() ?? true)) {
        _showing = false;
        return;
      }
      try {
        await sheet();
      } finally {
        _showing = false;
      }
    });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
