import 'package:flutter/material.dart';

/// Current state of one integration block in Settings › Connections.
enum ConnectionStatus { available, connected, attention }

/// Presentation snapshot computed by a [ConnectionBlock] for the current environment.
@immutable
class ConnectionSnapshot {
  const ConnectionSnapshot({
    required this.available,
    required this.status,
    required this.title,
    this.subtitle,
    this.warningMessage,
  });

  /// Whether the current device or build supports this integration.
  final bool available;
  final ConnectionStatus status;
  final String title;
  final String? subtitle;
  final String? warningMessage;
}

/// Self-contained integration block rendered dynamically by Connections.
abstract class ConnectionBlock {
  const ConnectionBlock();

  String get id;
  IconData get icon;

  /// Optional reactive source that triggers Connections and the Hub card to rebuild.
  Listenable? listenable(BuildContext context) => null;

  /// Refreshes external permission or connection state on open and app resume.
  Future<void> refresh(BuildContext context) async {}

  ConnectionSnapshot snapshot(BuildContext context);

  Future<void> open(BuildContext context);
}
