import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_routes.dart';
import '../../l10n/l10n.dart';
import '../../services/cloud/coach_api.dart';
import '../../services/cloud/coach_links.dart';
import '../../services/push/push_permission_ask.dart';
import '../../state/account_controller.dart';
import '../../state/client_coach_controller.dart';
import '../../state/profile_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../theme/layout.dart';
import '../../widgets/adaptive.dart';
import '../../widgets/buttons.dart';
import '../../widgets/common.dart';
import '../../widgets/glass.dart';

/// What a lifter sees after scanning or typing an invite: the coach, what the
/// coach will see, the body-data switch (off) and Accept (spec §2).
class AcceptCoachScreen extends StatefulWidget {
  const AcceptCoachScreen({super.key, required this.code});

  /// A scanned or typed invite: any form [CoachApi.codeFrom] reads.
  final String code;

  static const acceptKey = ValueKey('coach.accept');
  static const codeKey = ValueKey('coach.accept.code');

  @override
  State<AcceptCoachScreen> createState() => _AcceptCoachScreenState();
}

class _AcceptCoachScreenState extends State<AcceptCoachScreen> {
  late final ClientCoachController _controller;
  CoachPreview? _preview;
  var _loaded = false;
  var _body = false;

  @override
  void initState() {
    super.initState();
    _controller = ClientCoachController(
      api: context.read<CoachApi>(),
      links: context.read<CoachLinks>(),
      account: context.read<AccountController>(),
      // A link doesn't exist yet; nothing here changes one.
      linkId: () => null,
    );
    _load();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loaded = false);
    final p = await _controller.preview(widget.code);
    if (!mounted) return;
    setState(() {
      _preview = p;
      _loaded = true;
    });
  }

  Future<void> _accept() async {
    final nav = Navigator.of(context);
    final ask = context.read<PushPermissionAsk?>();
    final messenger = ScaffoldMessenger.of(context);
    ProfileController? profile;
    try {
      profile = context.read<ProfileController>();
    } on ProviderNotFoundException {
      profile = null;
    }
    final name = _preview?.name.trim() ?? '';
    if (!await _controller.accept(widget.code, body: _body) || !mounted) return;
    unawaited(profile?.setRoles(isClient: true));
    // Opened from a link as the only route: Home, not an empty navigator.
    if (nav.canPop()) {
      nav.pop();
    } else {
      unawaited(nav.pushReplacementNamed(AppRoutes.home));
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(name.isEmpty ? tr("You're now linked with your coach.") : tr("You're now coached by {0}.", [name])),
      ));
    // Now the lifter has a coach who will message them; once per install.
    await ask?.askOnce();
  }

  /// Settings › Account › Coach, where the coach this lifter has can be
  /// ended: the one underneath, else a new one.
  void _openCoach() {
    final nav = Navigator.of(context);
    final route = ModalRoute.of(context);
    var found = false;
    nav.popUntil((r) {
      if (r.settings.name == AppRoutes.myCoach && r != route) return found = true;
      return r.isFirst;
    });
    if (!found) unawaited(nav.pushNamed(AppRoutes.myCoach));
  }

  /// "K7Q2-MPX4" for a code that reads as one; null otherwise.
  String? get _shown {
    final raw = CoachApi.codeFrom(widget.code);
    return raw == null ? null : '${raw.substring(0, 4)}-${raw.substring(4)}';
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final preview = _preview;
      final error = _controller.error;
      final busy = _controller.busy;
      // A lookup that failed has nothing to accept; one that can be tried
      // again (no connection, a server fault) says so with a button.
      final retry = preview == null && _loaded && (error == CoachApiError.offline || error == CoachApiError.server);
      return GlassScaffold(
        maxWidth: kFormMaxWidth,
        appBar: AppBar(title: Text(tr('Coach'))),
        bottom: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Accepting again can't work until the other coach is ended.
              if (error == CoachApiError.alreadyCoached)
                PrimaryButton(label: tr('Open Coach settings'), wrap: true, onPressed: busy ? null : _openCoach)
              else if (preview != null)
                PrimaryButton(
                  key: AcceptCoachScreen.acceptKey,
                  label: tr('Accept'),
                  loading: busy,
                  wrap: true,
                  onPressed: busy ? null : _accept,
                )
              else if (retry)
                PrimaryButton(label: tr('Try again'), wrap: true, onPressed: _load),
              AdaptiveTextButton(label: tr('Cancel'), onPressed: busy ? null : () => Navigator.of(context).maybePop()),
            ],
          ),
        ),
        body: ListView(
          padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.xl),
          children: !_loaded
              ? const [
                  Padding(
                    padding: EdgeInsetsDirectional.only(top: AppSpacing.xxl),
                    child: Center(child: CircularProgressIndicator.adaptive()),
                  ),
                ]
              : preview == null
                  ? [if (error != null) InlineError(messageFor(error))]
                  : _details(context, preview, error),
        ),
      );
    },
  );

  List<Widget> _details(BuildContext context, CoachPreview preview, CoachApiError? error) {
    final p = context.palette;
    final name = preview.name.trim().isEmpty ? tr('Your coach') : preview.name.trim();
    final bytes = preview.avatarJpeg;
    final code = _shown;
    return [
      GlassPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                _avatar(p, name, bytes),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                      if ((preview.gym ?? '').isNotEmpty) Text(preview.gym!, style: TextStyle(color: p.textSecondary)),
                    ],
                  ),
                ),
              ],
            ),
            if ((preview.bio ?? '').isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(preview.bio!, style: TextStyle(color: p.textSecondary)),
            ],
            if (code != null) ...[
              const SizedBox(height: AppSpacing.sm),
              // The code reads left to right in every language.
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  code,
                  key: AcceptCoachScreen.codeKey,
                  textDirection: TextDirection.ltr,
                  style: TextStyle(color: p.textSecondary, letterSpacing: 1.2),
                ),
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: AppSpacing.md),
      GlassPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('{0} will see', [name]), style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: AppSpacing.xs),
            Text(tr('Your workouts and sets, your routines and programs, and your PRs.')),
            const SizedBox(height: AppSpacing.md),
            Material(
              type: MaterialType.transparency,
              child: SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                activeTrackColor: p.success,
                title: Text(tr('Body weight and InBody'), style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(
                  tr('Off by default. On, your coach sees your body weight, measurements and InBody scans.'),
                  style: context.secondaryText,
                ),
                value: _body,
                onChanged: _controller.busy ? null : (v) => setState(() => _body = v),
              ),
            ),
            Text(tr('Photos: only the ones you choose to share'), style: TextStyle(color: p.textSecondary)),
          ],
        ),
      ),
      const SizedBox(height: AppSpacing.md),
      Text(tr('You can end this at any time.'), style: TextStyle(color: p.textSecondary, fontSize: 13)),
      if (error != null) ...[const SizedBox(height: AppSpacing.md), InlineError(messageFor(error))],
    ];
  }

  Widget _avatar(AppPalette p, String name, Uint8List? bytes) {
    final initial = String.fromCharCode(name.trim().runes.first).toUpperCase();
    final fallback = Center(
      child: Text(initial, style: TextStyle(color: p.accentText, fontSize: 26, fontWeight: FontWeight.w700)),
    );
    return ExcludeSemantics(
      child: Container(
        width: 64,
        height: 64,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(shape: BoxShape.circle, color: p.accent.withValues(alpha: 0.16)),
        child: bytes == null
            ? fallback
            : Image.memory(bytes, fit: BoxFit.cover, errorBuilder: (_, _, _) => fallback),
      ),
    );
  }
}
