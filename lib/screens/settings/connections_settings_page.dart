import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../theme/app_palette.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/common.dart';
import '../../../widgets/glass.dart';
import '../../../widgets/settings_primitives.dart';
import 'connections/ai_connection_block.dart';
import 'connections/connection_block.dart';
import 'connections/health_connection_block.dart';

/// Registered user-directed connection blocks rendered dynamically by [ConnectionsSettingsPage].
const defaultConnectionBlocks = <ConnectionBlock>[
  HealthConnectionBlock(),
  AiConnectionBlock(),
];

/// Merged listenable across all [blocks] that expose reactive state.
Listenable? connectionsListenable(
  BuildContext context, [
  List<ConnectionBlock> blocks = defaultConnectionBlocks,
]) {
  final sources = [
    for (final b in blocks) ?b.listenable(context),
  ];
  return switch (sources.length) {
    0 => null,
    1 => sources.single,
    _ => Listenable.merge(sources),
  };
}

/// True when any available block in [blocks] reports [ConnectionStatus.attention].
bool connectionsHaveAttention(
  BuildContext context, [
  List<ConnectionBlock> blocks = defaultConnectionBlocks,
]) {
  for (final b in blocks) {
    final s = b.snapshot(context);
    if (s.available && s.status == ConnectionStatus.attention) return true;
  }
  return false;
}

/// Caches the merged block listenable and refreshes blocks on open and app resume.
class ConnectionsBuilder extends StatefulWidget {
  const ConnectionsBuilder({
    super.key,
    this.blocks = defaultConnectionBlocks,
    required this.builder,
  });

  final List<ConnectionBlock> blocks;
  final WidgetBuilder builder;

  @override
  State<ConnectionsBuilder> createState() => _ConnectionsBuilderState();
}

class _ConnectionsBuilderState extends State<ConnectionsBuilder> with WidgetsBindingObserver {
  Listenable? _listenable;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _listenable = connectionsListenable(context, widget.blocks);
  }

  @override
  void didUpdateWidget(ConnectionsBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(oldWidget.blocks, widget.blocks)) {
      _listenable = connectionsListenable(context, widget.blocks);
      _refresh();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  void _refresh() {
    for (final block in widget.blocks) {
      unawaited(block.refresh(context));
    }
  }

  @override
  Widget build(BuildContext context) {
    final listenable = _listenable;
    if (listenable == null) return widget.builder(context);
    return ListenableBuilder(
      listenable: listenable,
      builder: (context, _) => widget.builder(context),
    );
  }
}

/// Dynamic Connections page under Settings › Connections.
class ConnectionsSettingsPage extends StatelessWidget {
  const ConnectionsSettingsPage({super.key, this.blocks = defaultConnectionBlocks});

  final List<ConnectionBlock> blocks;

  @override
  Widget build(BuildContext context) => ConnectionsBuilder(
        blocks: blocks,
        builder: _buildList,
      );

  Widget _buildList(BuildContext context) {
    final p = context.palette;
    final entries = [
      for (final b in blocks)
        if (b.snapshot(context) case final snap when snap.available) (b, snap),
    ];
    final attentionEntries = [
      for (final e in entries)
        if (e.$2.status == ConnectionStatus.attention) e,
    ];
    final connectedEntries = [
      for (final e in entries)
        if (e.$2.status == ConnectionStatus.connected || e.$2.status == ConnectionStatus.attention) e,
    ];
    final availableEntries = [
      for (final e in entries)
        if (e.$2.status == ConnectionStatus.available) e,
    ];

    Widget buildGroup(List<(ConnectionBlock, ConnectionSnapshot)> items) => GlassPanel(
          padding: EdgeInsets.zero,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) Divider(height: 1, indent: 56, endIndent: 16, color: p.glassBorder),
                _ConnectionRow(block: items[i].$1, snapshot: items[i].$2),
              ],
            ],
          ),
        );

    return ListView(
      padding: const EdgeInsetsDirectional.fromSTEB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.lg,
        AppSpacing.xxl,
      ),
      children: [
        for (final (block, snap) in attentionEntries) ...[
          _AttentionCard(block: block, snapshot: snap),
          const SizedBox(height: AppSpacing.md),
        ],
        if (entries.isEmpty)
          GlassPanel(
            child: Text(
              tr('No connections available on this device.'),
              style: context.secondaryText,
            ),
          )
        else ...[
          if (connectedEntries.isNotEmpty) ...[
            SectionLabel(tr('Connected')),
            buildGroup(connectedEntries),
          ],
          if (availableEntries.isNotEmpty) ...[
            SectionLabel(tr('Available on this device')),
            buildGroup(availableEntries),
          ],
        ],
      ],
    );
  }
}

class _AttentionCard extends StatelessWidget {
  const _AttentionCard({required this.block, required this.snapshot});

  final ConnectionBlock block;
  final ConnectionSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GlassPanel(
      borderColor: p.warningText.withValues(alpha: 0.45),
      onTap: () => block.open(context),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, size: 20, color: p.warningText),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  snapshot.title,
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15, color: p.textPrimary),
                ),
                const SizedBox(height: 2),
                Text(
                  snapshot.warningMessage ?? snapshot.subtitle ?? '',
                  style: TextStyle(color: p.textSecondary, fontSize: 13),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          ExcludeSemantics(child: Icon(Icons.chevron_right_rounded, size: 22, color: p.textSecondary)),
        ],
      ),
    );
  }
}

class _ConnectionRow extends StatelessWidget {
  const _ConnectionRow({required this.block, required this.snapshot});

  final ConnectionBlock block;
  final ConnectionSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isAttention = snapshot.status == ConnectionStatus.attention;
    final isConnected = snapshot.status == ConnectionStatus.connected;
    final statusDot = (isAttention || isConnected)
        ? Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isAttention ? p.warningText : p.successText,
            ),
          )
        : null;

    return SettingsRow(
      rowKey: ValueKey('connections.${block.id}'),
      icon: block.icon,
      iconColor: isAttention ? p.warningText : null,
      title: snapshot.title,
      subtitle: snapshot.subtitle,
      badge: statusDot,
      onTap: () => block.open(context),
    );
  }
}
