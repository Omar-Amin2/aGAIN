import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../state/account_controller.dart';
import '../../state/account_return.dart';
import '../../state/history_store.dart';
import '../../state/routine_store.dart';
import '../../state/settings_controller.dart';
import '../../state/sync_controller.dart';
import '../../state/training_profile.dart';
import '../../theme/app_theme.dart';
import '../../utils/unit_default.dart';
import '../../widgets/buttons.dart';
import '../../widgets/glass.dart';
import '../../widgets/sync_widgets.dart';
import '../../l10n/l10n.dart';
import '../account_screen.dart';
import 'onboarding_frame.dart';

/// The phone's routines and workouts now, for [AccountReturn].
({int routines, int workouts}) phoneCounts(BuildContext context) => (
      routines: context.read<RoutineStore>().routines.length,
      workouts: context.read<HistoryStore>().sessions.where((s) => !s.isDeleted).length,
    );

/// Welcome's way back to an account (owner, 21 Oct): the sign-in page, and
/// once signed in, [WelcomeBackScreen] in its place. Back from the sign-in
/// without signing in changes nothing.
Future<void> openAccountReturn(BuildContext context) async {
  final nav = Navigator.of(context);
  final account = context.read<AccountController>();
  final counts = phoneCounts(context);
  context.read<AccountReturn>().begin(routines: counts.routines, workouts: counts.workouts);
  var moved = false;
  void onAccount() {
    if (moved || account.status != AccountStatus.signedIn) return;
    moved = true;
    nav.pushReplacement(WelcomeBackScreen.route());
  }

  final back = context.read<AccountReturn>();
  account.addListener(onAccount);
  try {
    await AccountScreen.push(context, signIn: true);
  } finally {
    account.removeListener(onAccount);
    // Backed out without signing in: what the phone holds next (an
    // import, say) is counted afresh at the next sign-in.
    if (!moved) back.clear();
  }
}

/// While a signed-in account's first download runs, before the app goes on:
/// to Home when the account brought routines or workouts, to question 1
/// when it is empty. It asks for what the account needs first (whose data
/// this phone's is, or moving the backup here), and offline offers Try
/// again or Continue without it. Nothing here names Pro or a price.
class WelcomeBackScreen extends StatefulWidget {
  const WelcomeBackScreen({super.key});

  static const routeName = '/welcome-back';

  static Route<void> route() => MaterialPageRoute<void>(
        settings: const RouteSettings(name: routeName),
        builder: (_) => const WelcomeBackScreen(),
      );

  @override
  State<WelcomeBackScreen> createState() => _WelcomeBackScreenState();
}

class _WelcomeBackScreenState extends State<WelcomeBackScreen> {
  bool _finishing = false;

  @override
  Widget build(BuildContext context) {
    // Back to Welcome mid-way is going on without it: if the workouts come
    // down during the questions, they offer Home instead of a plan going
    // on top of them.
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && !_finishing) context.read<AccountReturn>().continueWithout();
      },
      child: _build(context),
    );
  }

  Widget _build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final account = context.watch<AccountController>();
    final sync = maybeSync(context);
    final back = context.watch<AccountReturn>();
    context.watch<RoutineStore>();
    context.watch<HistoryStore>();
    final counts = phoneCounts(context);

    Widget body;
    if (account.status != AccountStatus.signedIn || sync == null) {
      body = _Message(title: tr('Welcome back'), line: tr('Sign in to bring your workouts back.'));
    } else {
      final status = sync.status;
      final done = sync.attachCount > 0 && !sync.firstSyncPending && !sync.isSyncing && status == BackupStatus.upToDate;
      if (status == BackupStatus.needsChoice || status == BackupStatus.off) {
        // The account page has the choice (and the agreement) already.
        body = _Message(
          title: tr('Welcome back'),
          line: status == BackupStatus.off
              ? tr('Turn on backup to bring your workouts back.')
              : tr('This phone has workouts of another account. Choose what to keep.'),
          actions: [PrimaryButton(label: tr('Continue'), onPressed: () => AccountScreen.push(context))],
        );
      } else if (status == BackupStatus.otherPhone) {
        body = _Message(
          title: tr('Welcome back'),
          line: tr('Your account is backing up another phone.'),
          actions: [PrimaryButton(label: tr('Restore to this phone'), onPressed: () => unawaited(sync.backUpThisPhone()))],
        );
      } else if (!sync.online || status == BackupStatus.waiting) {
        body = _Message(
          title: tr('Couldn\'t reach your account.'),
          line: tr('Check your connection, or go on and your workouts come down later.'),
          actions: [
            PrimaryButton(label: tr('Try again'), onPressed: () => unawaited(sync.syncNow())),
            const SizedBox(height: AppSpacing.sm),
            GlassButton(
              label: tr('Continue without it'),
              expand: true,
              height: 54,
              onPressed: () {
                _toQuestions(context, continuing: true);
              },
            ),
          ],
        );
      } else if (done && back.accountBrought(routines: counts.routines, workouts: counts.workouts)) {
        if (!_finishing) {
          _finishing = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) unawaited(finishFromAccount(context));
          });
        }
        body = _Waiting(line: syncStatusLine(sync));
      } else if (done) {
        body = _Message(
          title: tr('Welcome back'),
          line: tr('Your account is empty, so let\'s set you up.'),
          actions: [PrimaryButton(label: tr('Continue'), onPressed: () => _toQuestions(context))],
        );
      } else {
        body = _Waiting(line: syncStatusLine(sync));
      }
    }
    return GlassScaffold(
      appBar: AppBar(),
      body: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: DefaultTextStyle.merge(style: t.bodyLarge, child: body),
      ),
    );
  }

  /// To question 1, over Welcome; [continuing] without the download.
  void _toQuestions(BuildContext context, {bool continuing = false}) {
    final nav = Navigator.of(context);
    final back = context.read<AccountReturn>();
    _finishing = !continuing;
    nav.popUntil((r) => r.isFirst);
    if (continuing) back.continueWithout();
    startOnboarding(nav.context);
  }
}

/// Past Welcome with the account's workouts: the phone's unit (settings
/// don't sync), Home asks the level ([TrainingProfile
/// .completeOnboardingFromAccount]), and every page over Home closes.
Future<void> finishFromAccount(BuildContext context) async {
  final nav = Navigator.of(context);
  final training = context.read<TrainingProfile>();
  final settings = context.read<SettingsController>();
  final back = context.read<AccountReturn>();
  final locale = View.of(context).platformDispatcher.locale;
  if (!training.isOnboarded) await training.completeOnboardingFromAccount();
  back.clear();
  nav.popUntil((r) => r.isFirst);
  if (!settings.unitChosen) await settings.setUnit(await UnitDefault.device(locale: locale));
}

class _Waiting extends StatelessWidget {
  const _Waiting({required this.line});
  final String line;

  @override
  Widget build(BuildContext context) => _Message(
        title: tr('Welcome back'),
        line: line,
        top: const Padding(
          padding: EdgeInsets.only(bottom: AppSpacing.lg),
          child: CircularProgressIndicator.adaptive(),
        ),
      );
}

class _Message extends StatelessWidget {
  const _Message({required this.title, required this.line, this.actions = const [], this.top});
  final String title;
  final String line;
  final List<Widget> actions;
  final Widget? top;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Spacer(),
        ?top,
        Semantics(header: true, child: Text(title, textAlign: TextAlign.center, style: t.headlineSmall)),
        const SizedBox(height: AppSpacing.sm),
        Semantics(liveRegion: true, child: Text(line, textAlign: TextAlign.center)),
        const Spacer(),
        ...actions,
      ],
    );
  }
}
