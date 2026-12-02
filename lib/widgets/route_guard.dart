import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_routes.dart';
import '../l10n/l10n.dart';
import '../screens/account_screen.dart';
import '../screens/settings_screen.dart';
import '../state/account_controller.dart';
import '../state/client_data_store.dart';
import '../state/coach_gate.dart';
import '../state/coach_streams.dart';
import 'buttons.dart';

/// What a guarded route needs before it shows its screen.
enum RouteNeed {
  signedIn,
  backupOn,

  /// The coach switch ([CoachGate.enabled]): a client's screens.
  coach,

  /// [CoachGate.canCoach] (any account while the switch is on): a coach's
  /// own screens.
  coaching,
}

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
        onAction: () => SettingsScreen.openGroup(context, SettingsGroup.data),
      );
    }
    // Nothing coach-related shows while the switch is off (spec §14): no page,
    // no message, back to where they came from.
    // Never routed on a guess: until this account's own check answers, wait
    // (or say it can't, with a way to ask again) rather than pop or show.
    final coachNeed = needs.contains(RouteNeed.coach) || needs.contains(RouteNeed.coaching);
    if (coachNeed && !gate.settled) {
      if (!gate.checkFailed) {
        return Scaffold(appBar: AppBar(), body: const Center(child: CircularProgressIndicator.adaptive()));
      }
      return _NeedPage(
        line: tr("You're offline. Connect and try again."),
        action: tr('Try again'),
        onAction: () => unawaited(gate.refresh()),
      );
    }
    if (needs.contains(RouteNeed.coach) && !gate.enabled) return const _PopBack();
    if (needs.contains(RouteNeed.coaching) && !gate.canCoach) return const _PopBack();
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

/// Stands in front of a client's page (`AppRoutes.coachClient`): builds it
/// with [linkId]'s client while that link is one of the coach's active ones.
/// Progress while the list loads (a line instead after
/// [ClientDataStore.timeout]); once the link isn't there, at open or
/// later, [ClientLinkEnded].
class ClientLinkGate extends StatelessWidget {
  const ClientLinkGate({super.key, required this.linkId, required this.builder});

  final String linkId;
  final Widget Function(BuildContext, ClientSummary) builder;

  @override
  Widget build(BuildContext context) {
    final clients = context.watch<List<ClientSummary>?>();
    if (clients == null) return const _ClientsLoading();
    for (final c in clients) {
      if (c.link.id == linkId && c.link.active) return builder(context, c);
    }
    return const ClientLinkEnded();
  }
}

/// Progress, then after [ClientDataStore.timeout] the offline line rather
/// than an endless spinner. The list arriving replaces it either way.
class _ClientsLoading extends StatefulWidget {
  const _ClientsLoading();

  @override
  State<_ClientsLoading> createState() => _ClientsLoadingState();
}

class _ClientsLoadingState extends State<_ClientsLoading> {
  late final Timer _timer;
  bool _late = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(ClientDataStore.timeout, () {
      if (mounted) setState(() => _late = true);
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(),
        body: Center(
          child: _late
              ? Padding(
                  padding: const EdgeInsetsDirectional.all(24),
                  child: Text(tr("You're offline. Connect and try again."), textAlign: TextAlign.center),
                )
              : const CircularProgressIndicator.adaptive(),
        ),
      );
}

/// The coach no longer coaches this client: back to Clients (the one
/// underneath, else a new one), whatever was open over the page, with "You
/// no longer coach this client.". Never an error from reads the rules now
/// refuse. Blank until it leaves.
class ClientLinkEnded extends StatefulWidget {
  const ClientLinkEnded({super.key});

  @override
  State<ClientLinkEnded> createState() => _ClientLinkEndedState();
}

class _ClientLinkEndedState extends State<ClientLinkEnded> {
  /// Routes already leaving: the gate and the page can both see the end.
  static final _leaving = Expando<bool>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _leave());
  }

  void _leave() {
    if (!mounted) return;
    final route = ModalRoute.of(context);
    if (route == null || _leaving[route] == true || !route.isActive) return;
    _leaving[route] = true;
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    var found = false;
    nav.popUntil((r) {
      if (r.settings.name == AppRoutes.clients && r != route) return found = true;
      return r.isFirst;
    });
    if (!found) unawaited(nav.pushNamed(AppRoutes.clients));
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(tr('You no longer coach this client.'))));
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: SizedBox.shrink());
}
