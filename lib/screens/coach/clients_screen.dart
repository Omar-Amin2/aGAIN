import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/app_info.dart';
import '../../l10n/l10n.dart';
import '../../models/public_profile.dart';
import '../../services/cloud/coach_api.dart';
import '../../state/client_coach_controller.dart' show messageFor;
import '../../state/coach_controller.dart';
import '../../state/coach_streams.dart';
import '../../state/profile_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../widgets/adaptive.dart';
import '../../widgets/buttons.dart';
import '../../widgets/client_week_line.dart';
import '../../widgets/common.dart';
import '../../widgets/contact_buttons.dart';
import '../../widgets/glass.dart';
import '../../widgets/glass_nav_bar.dart';
import '../../widgets/profile_avatar.dart';
import '../../widgets/push_off_line.dart';
import 'chart_date.dart';
import 'client_screen.dart';
import 'invite_sheet.dart';

/// Settings › Account › Clients, the coach's side: who they coach, a way to
/// reach each, Remove, and Invite. A row opens the client's page. Also the
/// shell's 4th tab ([tab]) while the coach has a client.
class ClientsScreen extends StatefulWidget {
  const ClientsScreen({super.key, this.tab = false});

  /// Shown as a shell tab: a tab's header, and room under the tab bar.
  final bool tab;

  /// Wide enough for a row's buttons, narrow enough to read on a tablet.
  static const maxWidth = 720.0;

  @override
  State<ClientsScreen> createState() => _ClientsScreenState();
}

enum _RowAction { remove }

class _ClientsScreenState extends State<ClientsScreen> {
  late final CoachController _controller;

  /// Links being removed: gone from the list at once, back if the server
  /// refuses. Forgotten once the list no longer has them, because a client who
  /// accepts again gets the same link id and must show up.
  final _hidden = <String>{};
  CoachApiError? _error;

  @override
  void initState() {
    super.initState();
    _controller = CoachController(api: context.read<CoachApi>());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _remove(ClientSummary c) async {
    final name = _nameOf(c);
    final ok = await confirmDialog(
      context,
      title: tr('Remove {0}?', [name]),
      message: tr('They keep everything they logged; you stop seeing it.'),
      confirmLabel: tr('Remove'),
    );
    if (!ok || !mounted) return;
    if (_controller.busy) return;
    final id = c.link.id;
    setState(() {
      _hidden.add(id);
      _error = null;
    });
    final removed = await _controller.remove(id);
    if (!mounted || removed) return;
    setState(() {
      _hidden.remove(id);
      _error = _controller.error ?? CoachApiError.server;
    });
  }

  Future<void> _stopCoachRole(List<ClientSummary> clients) async {
    if (clients.isNotEmpty) {
      showSnack(context, tr('Remove clients first'));
      return;
    }
    final profile = _maybeProfile(context);
    if (profile == null) return;
    final ok = await profile.setRoles(isCoach: false);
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

  static bool _watchesCoachRole(BuildContext context) {
    try {
      return context.select<ProfileController, bool>((p) => p.profile?.isCoach ?? false);
    } on ProviderNotFoundException {
      return false;
    }
  }

  static String _nameOf(ClientSummary c) {
    final name = (c.profile?.name ?? '').trim();
    return name.isEmpty ? tr('Lifter') : name;
  }

  static bool _hasContact(PublicProfile? p) =>
      p != null &&
      (ContactButtons.whatsappUri(p.whatsapp) != null ||
          ContactButtons.phoneUri(p.phone) != null ||
          ContactButtons.instagramUri(p.instagram) != null);

  @override
  Widget build(BuildContext context) {
    final all = context.watch<List<ClientSummary>?>();
    if (all != null) _hidden.retainAll({for (final c in all) c.link.id});
    final clients = [
      for (final c in all ?? const <ClientSummary>[])
        if (!_hidden.contains(c.link.id)) c,
    ];
    final list = ListView(
        padding: EdgeInsetsDirectional.fromSTEB(
          AppSpacing.lg,
          AppSpacing.sm,
          AppSpacing.lg,
          widget.tab ? navClearance(context) + AppSpacing.lg : AppSpacing.xl,
        ),
        children: [
          PushOffLine(
            text: tr("Notifications are off for {0}, so you won't hear when a client accepts or finishes a workout.", [AppInfo.name]),
          ),
          if (_error != null) ...[InlineError(messageFor(_error!)), const SizedBox(height: AppSpacing.md)],
          if (all == null)
            const Padding(
              padding: EdgeInsetsDirectional.only(top: AppSpacing.xxl),
              child: Center(child: CircularProgressIndicator.adaptive()),
            )
          else if (clients.isEmpty)
            _empty(context)
          else ...[
            for (final c in clients) ...[_row(context, c), const SizedBox(height: AppSpacing.md)],
            // The AppBar's icon is easy to miss once the list has rows.
            GlassButton(
              label: tr('Invite a client'),
              icon: Icons.person_add_alt_1_rounded,
              expand: true,
              onPressed: () => showInviteSheet(context),
            ),
          ],
          if (all != null && (_watchesCoachRole(context) || clients.isNotEmpty)) ...[
            const SizedBox(height: AppSpacing.lg),
            Center(
              child: AdaptiveTextButton(
                label: tr('Stop being a coach'),
                onPressed: () => _stopCoachRole(clients),
              ),
            ),
          ],
        ],
      );
    final invite = tr('Invite a client');
    if (widget.tab) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: ClientsScreen.maxWidth),
          child: Column(
            children: [
              ScreenHeader(
                title: tr('Clients'),
                actions: [
                  GlassIconButton(
                    icon: Icons.person_add_alt_1_rounded,
                    tooltip: invite,
                    onPressed: () => showInviteSheet(context),
                  ),
                ],
              ),
              Expanded(child: list),
            ],
          ),
        ),
      );
    }
    return GlassScaffold(
      maxWidth: ClientsScreen.maxWidth,
      appBar: AppBar(
        title: Text(tr('Clients')),
        actions: [
          IconButton(
            icon: const Icon(Icons.person_add_alt_1_rounded),
            tooltip: invite,
            onPressed: () => showInviteSheet(context),
          ),
        ],
      ),
      body: list,
    );
  }

  Widget _empty(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.only(top: AppSpacing.xl),
    child: GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tr('Invite your first client'),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            tr('Show them a QR code or send a link. When they accept, they appear here.'),
            textAlign: TextAlign.center,
            style: context.secondaryText,
          ),
          const SizedBox(height: AppSpacing.lg),
          PrimaryButton(
            label: tr('Invite'),
            icon: Icons.person_add_alt_1_rounded,
            onPressed: () => showInviteSheet(context),
            wrap: true,
          ),
        ],
      ),
    ),
  );

  Widget _row(BuildContext context, ClientSummary c) {
    final p = context.palette;
    final name = _nameOf(c);
    return GlassPanel(
      onTap: () => openClient(context, c.link.id),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ProfileAvatar(uid: c.link.clientUid, version: c.profile?.photoVersion, name: name, size: 48),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      tr('Since {0}', [shortDate(c.link.createdAt)]),
                      style: TextStyle(color: p.textSecondary),
                    ),
                    ClientWeekLine(clientUid: c.link.clientUid),
                  ],
                ),
              ),
              // Off while a remove runs: a second one would only fail.
              ListenableBuilder(
                listenable: _controller,
                builder: (_, _) => PopupMenuButton<_RowAction>(
                enabled: !_controller.busy,
                tooltip: tr('More for {0}', [name]),
                onSelected: (_) => _remove(c),
                itemBuilder: (_) => [PopupMenuItem(value: _RowAction.remove, child: Text(tr('Remove')))],
                ),
              ),
            ],
          ),
          if (_hasContact(c.profile)) ...[
            const SizedBox(height: AppSpacing.md),
            ContactButtons(c.profile!),
          ],
        ],
      ),
    );
  }
}
