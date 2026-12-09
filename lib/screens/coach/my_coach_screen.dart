import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../app_routes.dart';
import '../../config/app_info.dart';
import '../../l10n/l10n.dart';
import '../../services/cloud/coach_api.dart';
import '../../services/cloud/coach_links.dart';
import '../../state/account_controller.dart';
import '../../state/client_coach_controller.dart';
import '../../state/coach_gate.dart';
import '../../state/coach_streams.dart';
import '../../state/profile_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../theme/layout.dart';
import '../../widgets/adaptive.dart';
import '../../widgets/buttons.dart';
import '../../widgets/coach_checkin_card.dart';
import '../../widgets/coach_program_card.dart';
import '../../widgets/common.dart';
import '../../widgets/contact_buttons.dart';
import '../../widgets/glass.dart';
import '../../widgets/profile_avatar.dart';
import '../../widgets/push_off_line.dart';
import 'scan_code_screen.dart';

/// Settings › Account › Coach, the lifter's side: who coaches them and what that coach
/// sees, or the way to link with one (scan or type an invite code).
class MyCoachScreen extends StatefulWidget {
  const MyCoachScreen({super.key});

  @override
  State<MyCoachScreen> createState() => _MyCoachScreenState();
}

class _MyCoachScreenState extends State<MyCoachScreen> {
  late final ClientCoachController _controller;
  String? _linkId;
  DateTime? _linkCreatedAt;

  /// The coach last shown, to tell when the link ends under this screen.
  HasCoach? _seen;

  /// The link End was tapped for here: its end needs no notice.
  String? _endingId;

  @override
  void initState() {
    super.initState();
    _controller = ClientCoachController(
      api: context.read<CoachApi>(),
      links: context.read<CoachLinks>(),
      account: context.read<AccountController>(),
      linkId: () => _linkId,
      linkCreatedAt: () => _linkCreatedAt,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    final nav = Navigator.of(context);
    final code = await ScanCodeScreen.open(context);
    if (code == null || !mounted) return;
    if (code == ScanCodeScreen.typeInstead) return _enter();
    nav.pushNamed(AppRoutes.acceptCoach, arguments: {'code': code});
  }

  Future<void> _enter() async {
    final nav = Navigator.of(context);
    final code = await showDialog<String>(context: context, builder: (_) => const _EnterCodeDialog());
    if (code != null && mounted) nav.pushNamed(AppRoutes.acceptCoach, arguments: {'code': code});
  }

  Future<void> _end(HasCoach has) async {
    final name = (has.coach?.name ?? '').trim();
    final ok = await confirmDialog(
      context,
      title: name.isEmpty ? tr('End coaching?') : tr('End coaching with {0}?', [name]),
      message: tr('They stop seeing your data at once. You keep your workouts and the programs they sent.'),
      confirmLabel: tr('End coaching'),
    );
    if (!ok || !mounted) return;
    _endingId = has.link.id;
    await _controller.end();
  }

  Future<void> _stopClientRole(MyCoach shown) async {
    if (shown is HasCoach) {
      showSnack(context, tr('End coaching first'));
      return;
    }
    final profile = _maybeProfile(context);
    if (profile == null) return;
    final ok = await profile.setRoles(isClient: false);
    if (!mounted) return;
    if (ok) {
      await Navigator.of(context).maybePop();
    } else if (profile.error != null) {
      showSnack(context, profile.error!);
    }
  }

  static ProfileController? _maybeProfile(BuildContext context) {
    try {
      return Provider.of<ProfileController>(context, listen: false);
    } on ProviderNotFoundException {
      return null;
    }
  }

  static bool _watchesClientRole(BuildContext context) {
    try {
      return context.select<ProfileController, bool>((p) => p.profile?.isClient ?? false);
    } on ProviderNotFoundException {
      return false;
    }
  }

  /// Once, when the link ends without End being tapped on this phone (the
  /// coach removed the client): the screen doesn't just turn into "Link with
  /// a coach" with no word why.
  void _noticeEnd(MyCoach coach) {
    if (coach is HasCoach) {
      _seen = coach;
      return;
    }
    final seen = _seen;
    if (coach is! NoCoach || seen == null) return;
    _seen = null;
    if (seen.link.id == _endingId) {
      _endingId = null;
      return;
    }
    final name = (seen.coach?.name ?? '').trim();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      showSnack(context, name.isEmpty ? tr('Coaching has ended.') : tr('Coaching with {0} has ended.', [name]));
    });
  }

  @override
  Widget build(BuildContext context) {
    final coach = context.watch<MyCoach>();
    _noticeEnd(coach);
    _linkId = coach is HasCoach ? coach.link.id : null;
    _linkCreatedAt = coach is HasCoach ? coach.link.createdAt : null;
    return GlassScaffold(
      maxWidth: kFormMaxWidth,
      appBar: AppBar(title: Text(tr('Coach'))),
      body: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          // Unlinked at once after End, without waiting for the stream; linked
          // again if the end is refused later.
          final shown = switch (coach) {
            HasCoach(:final link) when _controller.hides(link) => const NoCoach(),
            _ => coach,
          };
          return ListView(
          padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.xl),
          children: switch (shown) {
            MyCoachLoading() => const [
              Padding(
                padding: EdgeInsetsDirectional.only(top: AppSpacing.xxl),
                child: Center(child: CircularProgressIndicator.adaptive()),
              ),
            ],
            MyCoachError() => [_errorPanel(context)],
            NoCoach() => _unlinked(context, shown),
            HasCoach() => _linked(context, shown),
          },
        );
        },
      ),
    );
  }

  Widget _errorPanel(BuildContext context) => GlassPanel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InlineError(messageFor(CoachApiError.server)),
        const SizedBox(height: AppSpacing.md),
        // The streams listen again on their own, pausing longer each time;
        // all a screen can ask is the coach switch again.
        PrimaryButton(label: tr('Try again'), onPressed: () => context.read<CoachGate>().refresh(), wrap: true),
      ],
    ),
  );

  List<Widget> _unlinked(BuildContext context, MyCoach shown) {
    final p = context.palette;
    final error = _controller.error;
    final isClient = _watchesClientRole(context);
    return [
      GlassPanel(
        child: Text(
          tr('Link with a coach to let them see your workouts and send you programs. Scan the QR code they show you, or type their code.'),
          style: TextStyle(color: p.textSecondary),
        ),
      ),
      const SizedBox(height: AppSpacing.lg),
      if (error != null) ...[InlineError(messageFor(error)), const SizedBox(height: AppSpacing.sm)],
      PrimaryButton(label: tr('Scan code'), icon: Icons.qr_code_scanner_rounded, onPressed: _scan, wrap: true),
      const SizedBox(height: AppSpacing.sm),
      GlassButton(label: tr('Enter code'), icon: Icons.keyboard_outlined, expand: true, onPressed: _enter),
      if (isClient) ...[
        const SizedBox(height: AppSpacing.lg),
        Center(
          child: AdaptiveTextButton(
            label: tr('Stop being a client'),
            onPressed: () => _stopClientRole(shown),
          ),
        ),
      ],
    ];
  }

  List<Widget> _linked(BuildContext context, HasCoach has) {
    final p = context.palette;
    final profile = has.coach;
    final name = (profile?.name ?? '').trim().isEmpty ? tr('Your coach') : profile!.name.trim();
    final gym = profile?.gym ?? '';
    final bio = profile?.bio ?? '';
    final error = _controller.error;
    final isClient = _watchesClientRole(context);
    return [
      PushOffLine(
        text: tr("Notifications are off for {0}, so you won't hear when your coach sends you something.", [AppInfo.name]),
      ),
      GlassPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                ProfileAvatar(uid: has.link.coachUid, version: profile?.photoVersion, name: name, size: 64),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                      ),
                      if (gym.isNotEmpty) Text(gym, style: TextStyle(color: p.textSecondary)),
                    ],
                  ),
                ),
              ],
            ),
            if (bio.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(bio, style: TextStyle(color: p.textSecondary)),
            ],
            if (profile != null) ...[
              const SizedBox(height: AppSpacing.md),
              ContactButtons(profile),
            ],
          ],
        ),
      ),
      const SizedBox(height: AppSpacing.md),
      // What the coach sent and the client hasn't started, Not now or not.
      const CoachProgramCard(),
      // A check-in the coach asked for that is still open.
      const CoachCheckinCard(),
      GlassPanel(
        child: Material(
          type: MaterialType.transparency,
          child: SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            activeTrackColor: p.success,
            title: Text(tr('Body weight and InBody'), style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(
              tr('Off by default. On, your coach sees your body weight, measurements and InBody scans.'),
              style: context.secondaryText,
            ),
            value: has.link.shareBody,
            onChanged: _controller.busy ? null : _controller.setShareBody,
          ),
        ),
      ),
      const SizedBox(height: AppSpacing.sm),
      Padding(
        padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpacing.sm),
        child: Text(
          tr('Photos: only the ones you choose to share'),
          style: TextStyle(color: p.textSecondary, fontSize: 13),
        ),
      ),
      if (error != null) ...[const SizedBox(height: AppSpacing.md), InlineError(messageFor(error))],
      const SizedBox(height: AppSpacing.lg),
      Center(
        child: AdaptiveTextButton(
          label: tr('End coaching'),
          isDestructiveAction: true,
          onPressed: _controller.busy ? null : () => _end(has),
        ),
      ),
      if (isClient)
        Center(
          child: AdaptiveTextButton(
            label: tr('Stop being a client'),
            onPressed: () => _stopClientRole(has),
          ),
        ),
    ];
  }
}

/// Types an invite code: shown as `XXXX-XXXX` while it is typed, or a pasted
/// invite link as it is. Pops the 8 raw characters for the accept screen,
/// which looks the code up.
class _EnterCodeDialog extends StatefulWidget {
  const _EnterCodeDialog();

  @override
  State<_EnterCodeDialog> createState() => _EnterCodeDialogState();
}

class _EnterCodeDialogState extends State<_EnterCodeDialog> {
  final _text = TextEditingController();
  var _invalid = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    final code = CoachApi.codeFrom(_text.text);
    if (code == null) {
      setState(() => _invalid = true);
      return;
    }
    Navigator.of(context).pop(code);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('Enter code')),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // A code is written left to right whatever the app's language.
        TextField(
          controller: _text,
          autofocus: true,
          textDirection: TextDirection.ltr,
          textCapitalization: TextCapitalization.characters,
          autocorrect: false,
          enableSuggestions: false,
          inputFormatters: [CodeFormatter()],
          onChanged: (_) => setState(() => _invalid = false),
          onSubmitted: (_) => _submit(),
          decoration: const InputDecoration(hintText: 'K7Q2-MPX4'),
        ),
        if (_invalid) ...[
          const SizedBox(height: AppSpacing.sm),
          InlineError(messageFor(CoachApiError.invalidCode)),
        ],
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(tr('Cancel'), style: TextStyle(color: context.palette.textSecondary)),
      ),
      TextButton(
        onPressed: _submit,
        child: Text(tr('Continue'), style: const TextStyle(fontWeight: FontWeight.w700)),
      ),
    ],
  );
}

/// Upper-cases a code and puts the dash in after four characters. Anything
/// with a `/` or `:` is a pasted link and is left alone. The cursor stays
/// among the same characters, and a backspace straight after the dash takes
/// the character before it.
class CodeFormatter extends TextInputFormatter {
  static String _dashed(String s) => s.length > 4 ? '${s.substring(0, 4)}-${s.substring(4)}' : s;

  @override
  TextEditingValue formatEditUpdate(TextEditingValue old, TextEditingValue next) {
    final t = next.text;
    if (t.contains('/') || t.contains(':')) return next;
    final dropped = RegExp(r'[\s-]');
    var cursor = next.selection.isValid ? next.selection.extentOffset.clamp(0, t.length) : t.length;
    // Deleting only the dash would put it straight back: take the letter
    // before it instead.
    var text = t;
    if (t.length > 4 && old.text.replaceFirst('-', '') == t && old.text != t) {
      text = t.substring(0, 3) + t.substring(4);
      cursor = 3;
    }
    // Where the cursor falls among the letters, ignoring dashes and spaces.
    final before = text.substring(0, cursor.clamp(0, text.length)).replaceAll(dropped, '').length;
    var s = text.replaceAll(dropped, '').toUpperCase();
    if (s.length > 8) s = s.substring(0, 8);
    final out = _dashed(s);
    final at = before.clamp(0, s.length);
    final offset = s.length > 4 && at > 4 ? at + 1 : at;
    return TextEditingValue(text: out, selection: TextSelection.collapsed(offset: offset.clamp(0, out.length)));
  }
}
