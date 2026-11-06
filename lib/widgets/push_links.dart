import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../services/push/push_messaging.dart';
import '../services/push/push_route.dart';
import '../state/account_controller.dart';
import '../state/coach_gate.dart';
import '../state/coach_streams.dart';

/// What outlives a [PushLinks]: the launch tap is read once per process, and
/// a tap still waiting is kept when the app is built again (a language
/// switch, F225). Keyed by the messaging service, which lives as long as the
/// app does.
class _Carry {
  var launchRead = false;

  /// The State on screen now, which taps and a banner's Open go to even when
  /// the State that asked has been disposed (the app built again).
  _PushLinksState? live;
  PushPayload? held;
  DateTime? expires;
}

final _carried = Expando<_Carry>('PushLinks');

/// Coach pushes in the app (plan 3). While Coach is on, a push that arrives
/// with the app open shows as a banner with **Open**; a tap on one (this
/// banner's, a notification's, or the one that launched the app) opens its
/// screen over whatever shows, as [pushRoute] says.
///
/// A tap waits for [CoachGate.settled] (up to [heldFor], then it is dropped:
/// never routed on a guess), is dropped when the gate is off for the
/// signed-in account, and when it is on waits up to [meWait] for the coach
/// to load. A newer tap replaces one still waiting.
///
/// It sits in `AppGate` inside `LiveActivityLinks`, so it sees the tap that
/// launched the app. Nothing runs without a [PushMessaging].
class PushLinks extends StatefulWidget {
  const PushLinks({super.key, required this.child});

  final Widget child;

  /// How long a tap waits for the coach switch to be known.
  static const heldFor = Duration(minutes: 10);

  /// How long a tap waits for [MyCoach] to load once the gate is on.
  static const meWait = Duration(seconds: 10);

  /// How long a banner stays up.
  static const bannerFor = Duration(seconds: 6);

  @override
  State<PushLinks> createState() => _PushLinksState();
}

class _PushLinksState extends State<PushLinks> {
  PushMessaging? _push;
  late final CoachGate _gate;
  final _subs = <StreamSubscription<PushPayload>>[];
  MyCoach _me = const MyCoachLoading();

  /// Whether [_me] was read with Coach on. A tap held until the gate turns
  /// on sees the [MyCoach] of before it (no coach), not the one now loading.
  var _meCurrent = false;

  PushPayload? _held;
  DateTime? _expires;
  Timer? _expiry, _meTimer;
  var _meGaveUp = false;

  @override
  void initState() {
    super.initState();
    final push = _push = context.read<PushMessaging?>();
    if (push == null) return;
    _gate = context.read<CoachGate>()..addListener(_advance);
    _subs
      ..add(push.opened.listen(_tap))
      ..add(push.foreground.listen(_banner));
    final carry = _carried[push] ??= _Carry();
    carry.live = this;
    final held = carry.held, expires = carry.expires;
    carry
      ..held = null
      ..expires = null;
    if (held != null && expires != null && expires.isAfter(clock.now())) _hold(held, expires);
    if (!carry.launchRead) {
      carry.launchRead = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final first = await push.initial();
        if (first == null) return;
        // Built again meanwhile: the State on screen now takes it, or the
        // next one does.
        final live = carry.live;
        if (live != null) {
          live._tap(first);
        } else {
          carry
            ..held = first
            ..expires = clock.now().add(PushLinks.heldFor);
        }
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_push == null) return;
    _me = Provider.of<MyCoach>(context);
    _meCurrent = _gate.settled && _gate.enabled;
    // Routing mid-build would push while the tree is being built.
    if (_held != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _advance();
      });
    }
  }

  @override
  void dispose() {
    final push = _push;
    if (push != null) {
      _gate.removeListener(_advance);
      for (final s in _subs) {
        s.cancel();
      }
      final carry = _carried[push]!;
      final held = _held, expires = _expires;
      if (identical(carry.live, this)) {
        carry
          ..live = null
          ..held = held
          ..expires = expires;
      } else if (held != null && expires != null) {
        // The new State was built before this one went.
        carry.live
          ?.._hold(held, expires)
          .._advance();
      }
    }
    _expiry?.cancel();
    _meTimer?.cancel();
    super.dispose();
  }

  void _tap(PushPayload p) {
    if (!mounted) return;
    _hold(p, clock.now().add(PushLinks.heldFor));
    _advance();
  }

  void _hold(PushPayload p, DateTime expires) {
    _expiry?.cancel();
    _meTimer?.cancel();
    _meTimer = null;
    _meGaveUp = false;
    _held = p;
    _expires = expires;
    _expiry = Timer(expires.difference(clock.now()), _drop);
  }

  void _drop() {
    _expiry?.cancel();
    _meTimer?.cancel();
    _meTimer = null;
    _held = _expires = null;
  }

  /// Routes the held tap when it can be: the gate settled, and for a
  /// signed-in lifter with Coach on, their coach loaded (or [PushLinks.meWait] gone).
  void _advance() {
    final p = _held;
    if (p == null || !mounted) return;
    if (!_gate.settled) {
      // Held until it is (or the tap expires); the coach wait starts over.
      _meTimer?.cancel();
      _meTimer = null;
      return;
    }
    final account = context.read<AccountController>();
    final uid = account.status == AccountStatus.signedIn ? account.user?.uid : null;
    if (uid != null) {
      if (!_gate.enabled) return _drop();
      if ((_me is MyCoachLoading || !_meCurrent) && !_meGaveUp) {
        _meTimer ??= Timer(PushLinks.meWait, () {
          _meTimer = null;
          _meGaveUp = true;
          _advance();
        });
        return;
      }
    }
    _drop();
    _open(p, uid);
  }

  void _open(PushPayload p, String? uid) {
    final route = pushRoute(p, uid: uid, me: _me);
    if (route == null) return;
    final navigator = Navigator.of(context);
    for (final (name, arguments) in route.pages) {
      unawaited(navigator.pushNamed<void>(name, arguments: arguments));
    }
    final notice = route.notice;
    if (notice == null) return;
    final text = switch (notice) {
      PushNotice.signedOut => tr('Sign in to see this.'),
      PushNotice.ended => tr('That coaching has ended.'),
      PushNotice.otherAccount => tr('That notification was for another account.'),
    };
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  void _banner(PushPayload p) {
    if (!mounted || !_gate.enabled) return;
    final title = p.title, body = p.body;
    if ((title ?? '').isEmpty && (body ?? '').isEmpty) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: PushLinks.bannerFor,
          // A snack bar with an action stays until dismissed unless told not to.
          persist: false,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (title != null && title.isNotEmpty) Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
              if (body != null && body.isNotEmpty) Text(body),
            ],
          ),
          action: SnackBarAction(label: tr('Open'), onPressed: () => _carried[_push!]?.live?._tap(p)),
        ),
      );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
