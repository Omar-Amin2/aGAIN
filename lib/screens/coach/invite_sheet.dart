import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../config/app_info.dart';
import '../../l10n/l10n.dart';
import '../../services/cloud/coach_api.dart';
import '../../services/file_sharer.dart';
import '../../services/push/push_permission_ask.dart';
import '../../state/client_coach_controller.dart' show messageFor;
import '../../state/coach_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../widgets/buttons.dart';
import '../../widgets/common.dart';
import 'chart_date.dart';

/// Makes a new invite and shows it: the code to read out, the QR code to
/// scan, and Share and Copy for sending the link.
Future<void> showInviteSheet(BuildContext context) =>
    showGlassSheet<void>(context, builder: (_) => const InviteSheet());

class InviteSheet extends StatefulWidget {
  const InviteSheet({super.key});

  /// The `XXXX-XXXX` code, for tests.
  static const codeKey = Key('invite-code');

  @override
  State<InviteSheet> createState() => _InviteSheetState();
}

class _InviteSheetState extends State<InviteSheet> {
  late final CoachController _controller;
  CoachInvite? _invite;
  final _share = GlobalKey();
  bool _copied = false;
  Timer? _copiedTimer;
  static const _copiedFor = Duration(seconds: 2);

  @override
  void initState() {
    super.initState();
    _controller = CoachController(api: context.read<CoachApi>());
    _make();
    // Clients will accept and finish workouts while the app is closed; once
    // per install, so the next opening doesn't ask.
    unawaited(context.read<PushPermissionAsk?>()?.askOnce());
  }

  @override
  void dispose() {
    _copiedTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  /// One invite per opening; Try again makes it after a failure. The call
  /// ends within the API's timeout, so the spinner can't go on forever.
  Future<void> _make() async {
    final invite = await _controller.invite();
    if (mounted && invite != null) setState(() => _invite = invite);
  }

  /// The link and code, and when the code stops working, so the client
  /// doesn't find out only on accepting.
  String _message(CoachInvite i) => tr(
    'Join me on {0}: {1} (code {2}, expires {3})',
    [AppInfo.name, i.link.toString(), i.code, shortDate(i.expiresAt)],
  );

  Rect? _origin() {
    final box = _share.currentContext?.findRenderObject() as RenderBox?;
    return box == null || !box.hasSize ? null : box.localToGlobal(Offset.zero) & box.size;
  }

  Future<void> _send(CoachInvite i) async {
    final sharer = context.read<FileSharer>();
    final messenger = ScaffoldMessenger.of(context);
    final origin = _origin();
    try {
      await sharer.shareText(_message(i), subject: tr('Join me on {0}', [AppInfo.name]), origin: origin);
    } on Object catch (e) {
      debugPrint('Invite share: $e');
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(tr("Couldn't share the invite. Try again."))));
    }
  }

  Future<void> _copy(CoachInvite i) async {
    await Clipboard.setData(ClipboardData(text: _message(i)));
    if (!mounted) return;
    HapticFeedback.lightImpact();
    unawaited(SemanticsService.sendAnnouncement(View.of(context), tr('Copied'), Directionality.of(context)));
    // A snackbar would sit behind the modal sheet; show confirmation on the button.
    setState(() => _copied = true);
    _copiedTimer?.cancel();
    _copiedTimer = Timer(_copiedFor, () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final invite = _invite;
    return SingleChildScrollView(
      child: Material(
        type: MaterialType.transparency,
        child: ListenableBuilder(
          listenable: _controller,
          builder: (context, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr('Invite a client'), style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: AppSpacing.md),
              if (invite != null)
                ..._invited(context, invite)
              else if (_controller.error != null)
                ..._failed(_controller.error!)
              else
                ...const [
                  Padding(
                    padding: EdgeInsetsDirectional.symmetric(vertical: AppSpacing.xl),
                    child: Center(child: CircularProgressIndicator.adaptive()),
                  ),
                ],
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _failed(CoachApiError error) => [
    InlineError(messageFor(error)),
    const SizedBox(height: AppSpacing.md),
    PrimaryButton(label: tr('Try again'), onPressed: _make, wrap: true),
  ];

  List<Widget> _invited(BuildContext context, CoachInvite invite) {
    final p = context.palette;
    return [
      // White behind the code whatever the theme: a QR code on a dark
      // background doesn't scan.
      Center(
        child: QrImageView(
          data: invite.link.toString(),
          // Smaller at large text, so the code and Share stay in reach.
          size: MediaQuery.textScalerOf(context).scale(10) > 15 ? 140 : 200,
          backgroundColor: Colors.white,
          // A four-module quiet zone and medium correction, so a phone across
          // the gym still reads it off a dark sheet.
          padding: const EdgeInsets.all(16),
          errorCorrectionLevel: QrErrorCorrectLevel.M,
          semanticsLabel: tr('QR code for your invite link'),
        ),
      ),
      const SizedBox(height: AppSpacing.md),
      // A code is read left to right whatever the app's language; scaled
      // down, not wrapped, when large text makes it wider than the sheet.
      Directionality(
        textDirection: TextDirection.ltr,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            invite.code,
            key: InviteSheet.codeKey,
            maxLines: 1,
            textDirection: TextDirection.ltr,
            style: const TextStyle(fontSize: 36, fontWeight: FontWeight.w800, letterSpacing: 3),
          ),
        ),
      ),
      const SizedBox(height: AppSpacing.xs),
      Text(
        tr('Expires {0}', [shortDate(invite.expiresAt)]),
        textAlign: TextAlign.center,
        style: TextStyle(color: p.textSecondary),
      ),
      const SizedBox(height: AppSpacing.lg),
      PrimaryButton(
        key: _share,
        label: tr('Share'),
        icon: Icons.ios_share_rounded,
        onPressed: () => _send(invite),
        wrap: true,
      ),
      const SizedBox(height: AppSpacing.sm),
      GlassButton(
        label: _copied ? tr('Copied') : tr('Copy'),
        icon: _copied ? Icons.check_rounded : Icons.copy_rounded,
        color: _copied ? p.successText : null,
        expand: true,
        onPressed: () => _copy(invite),
      ),
      const SizedBox(height: AppSpacing.md),
      // After the buttons: at large text this is the part that scrolls away.
      Text(
        tr('They scan the QR code in {0}, or type the code, under Settings › Account › Coach.', [AppInfo.name]),
        textAlign: TextAlign.center,
        style: context.secondaryText,
      ),
    ];
  }
}
