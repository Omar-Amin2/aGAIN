import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_routes.dart';
import '../l10n/l10n.dart';
import '../services/app_links.dart';
import '../services/cloud/coach_api.dart';
import '../state/account_controller.dart';
import '../state/coach_gate.dart';

/// What outlives an [InviteLinks]: the launch link is read once per process,
/// and a link still waiting is kept when the app is built again (a language
/// switch). Keyed by the link source, which lives as long as the app does.
class _Carry {
  var launchRead = false;

  /// The State on screen now, which links go to even when the State that
  /// asked has been disposed (the app built again).
  _InviteLinksState? live;
  String? held;
  DateTime? expires;
}

final _carried = Expando<_Carry>('InviteLinks');

/// A coach's invite link opened in the app (plan 3): the link that launched
/// it, or one opened while it runs, opens the accept screen with the code.
/// Only `https://againgym.web.app/c/<code>` counts ([CoachApi.codeFrom]).
///
/// A link waits for [CoachGate.settled] (up to [heldFor], then it is dropped:
/// never routed on a guess). Once settled, signed out it opens the accept
/// screen anyway, where the route guard asks to sign in; signed in with the
/// coach switch off it says so; with it on it opens the accept screen, for
/// any account: being coached needs no place on the allow-list (owner, 17
/// Nov), only coaching does ([CoachGate.canCoach]). A newer link
/// replaces one still waiting.
///
/// It sits in `AppGate`, so it sees the link that launched the app.
class InviteLinks extends StatefulWidget {
  const InviteLinks({super.key, required this.child});

  final Widget child;

  /// How long a link waits for the coach switch to be known.
  static const heldFor = Duration(minutes: 10);

  @override
  State<InviteLinks> createState() => _InviteLinksState();
}

class _InviteLinksState extends State<InviteLinks> {
  late final AppLinkSource _source;
  late final CoachGate _gate;
  StreamSubscription<Uri>? _sub;

  String? _held;
  DateTime? _expires;
  Timer? _expiry;

  @override
  void initState() {
    super.initState();
    final source = _source = context.read<AppLinkSource>();
    _gate = context.read<CoachGate>()..addListener(_advance);
    _sub = source.links.listen(_link);
    final carry = _carried[source] ??= _Carry();
    carry.live = this;
    final held = carry.held, expires = carry.expires;
    carry
      ..held = null
      ..expires = null;
    if (held != null && expires != null && expires.isAfter(clock.now())) {
      _hold(held, expires);
      // Routing mid-build would push while the tree is being built.
      WidgetsBinding.instance.addPostFrameCallback((_) => _advance());
    }
    if (!carry.launchRead) {
      carry.launchRead = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final first = await source.takeInitial();
        if (first == null) return;
        // Built again meanwhile: the State on screen now takes it, or the
        // next one does.
        final live = carry.live;
        final code = CoachApi.codeFrom(first.toString());
        if (code == null) return;
        if (live != null) {
          live._receive(code);
        } else {
          carry
            ..held = code
            ..expires = clock.now().add(InviteLinks.heldFor);
        }
      });
    }
  }

  @override
  void dispose() {
    _gate.removeListener(_advance);
    _sub?.cancel();
    final carry = _carried[_source]!;
    final held = _held, expires = _expires;
    if (identical(carry.live, this)) {
      carry
        ..live = null
        ..held = held
        ..expires = expires;
    } else if (held != null && expires != null) {
      // The new State was built before this one went; its own newer link,
      // if it holds one, stays.
      final live = carry.live;
      if (live != null && live._held == null) {
        live._hold(held, expires);
        // Not while the tree is being finalized.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (live.mounted) live._advance();
        });
      }
    }
    _expiry?.cancel();
    super.dispose();
  }

  void _link(Uri uri) {
    final code = CoachApi.codeFrom(uri.toString());
    if (code != null) _receive(code);
  }

  void _receive(String code) {
    if (!mounted) return;
    _hold(code, clock.now().add(InviteLinks.heldFor));
    _advance();
  }

  void _hold(String code, DateTime expires) {
    _expiry?.cancel();
    _held = code;
    _expires = expires;
    _expiry = Timer(expires.difference(clock.now()), _drop);
  }

  void _drop() {
    _expiry?.cancel();
    _held = _expires = null;
  }

  /// Opens the held link when it can be: the coach switch is known.
  void _advance() {
    final code = _held;
    if (code == null || !mounted || !_gate.settled) return;
    _drop();
    final account = context.read<AccountController>();
    if (account.status == AccountStatus.signedIn && !_gate.enabled) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(tr("Coach invites aren't open for this account yet."))));
      return;
    }
    unawaited(Navigator.of(context).pushNamed<void>(AppRoutes.acceptCoach, arguments: {'code': code}));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
