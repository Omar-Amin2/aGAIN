import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../screens/account_screen.dart';
import '../screens/backup_screen.dart';
import '../state/account_controller.dart';
import '../state/coach_gate.dart';
import 'buttons.dart';

/// What a guarded route needs before it shows its screen.
enum RouteNeed { signedIn, backupOn, coach }

/// Stands in front of a route that needs an account, Back up & sync or the
/// coach switch (`AppRoutes.guarded`), so a deep link or a stale tap lands on
/// the way to satisfy the need, not on a screen that can't work.
///
/// Checked in that order: signed out wins over the coach switch, which is off
/// while signed out. Watches both, so once the need is met the screen shows in
/// this same route and the lifter lands where they asked to go.
class RouteGuard extends StatelessWidget {
  const RouteGuard({super.key, required this.needs, required this.builder});

  final Set<RouteNeed> needs;
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) {
    final account = context.watch<AccountController>();
    final gate = context.watch<CoachGate>();
    if (needs.contains(RouteNeed.signedIn) && !account.isSignedIn) {
      return _NeedPage(
        line: tr('Sign in to continue.'),
        action: tr('Sign in'),
        onAction: () => Navigator.of(context).push(AccountScreen.route()),
      );
    }
    if (needs.contains(RouteNeed.backupOn) && !account.backupEnabled) {
      return _NeedPage(
        line: tr('This needs Back up & sync.'),
        action: tr('Turn on Back up & sync'),
        onAction: () => openBackupScreen(context),
      );
    }
    // Nothing coach-related shows while the switch is off (spec §14): no page,
    // no message, back to where they came from.
    if (needs.contains(RouteNeed.coach) && !gate.enabled) return const _PopBack();
    return builder(context);
  }
}

class _NeedPage extends StatelessWidget {
  const _NeedPage({required this.line, required this.action, required this.onAction});

  final String line;
  final String action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(),
        body: Center(
          child: Padding(
            padding: const EdgeInsetsDirectional.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(line, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 20),
              PrimaryButton(label: action, onPressed: onAction, wrap: true),
            ]),
          ),
        ),
      );
}

/// Leaves the route on its first frame; blank until then.
class _PopBack extends StatefulWidget {
  const _PopBack();

  @override
  State<_PopBack> createState() => _PopBackState();
}

class _PopBackState extends State<_PopBack> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).maybePop();
    });
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: SizedBox.shrink());
}
