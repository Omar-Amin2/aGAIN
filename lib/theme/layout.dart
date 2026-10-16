import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'app_theme.dart';

/// Material 3 window size classes, by available width.
enum WindowSize {
  /// Phones in portrait (< 600).
  compact,

  /// Large phones in landscape, small tablets, foldables (600-839).
  medium,

  /// Tablets and desktops (>= 840).
  expanded;

  static WindowSize of(double width) => width >= 840
      ? WindowSize.expanded
      : width >= 600
          ? WindowSize.medium
          : WindowSize.compact;
}

extension AdaptiveContext on BuildContext {
  WindowSize get windowSize => WindowSize.of(MediaQuery.sizeOf(this).width);

  /// From 600 dp (tablets, foldables, an 800 dp tablet in portrait) a side
  /// rail; phones keep the bottom tab bar.
  bool get useNavRail => windowSize != WindowSize.compact;

  /// Readable width for a screen's content column.
  double get contentMaxWidth => switch (windowSize) {
        WindowSize.compact => 640,
        WindowSize.medium => 760,
        WindowSize.expanded => 1120,
      };

  /// Horizontal page padding: roomier on bigger screens.
  double get pagePadding => switch (windowSize) {
        WindowSize.compact => AppSpacing.gutter,
        WindowSize.medium => AppSpacing.xl,
        WindowSize.expanded => AppSpacing.xxl,
      };
}

/// The widest forms, bottom sheets and dialogs grow, in dp: on a tablet a
/// full-width form puts its fields and button too far apart. Phones are
/// narrower, so this only shows on tablets and in landscape. Sheets
/// (`showGlassSheet`) and the dialogs with fields use it, a form screen
/// passes it to `GlassScaffold.maxWidth` (the routine builder), and a card
/// of fields to `GlassPanel.contentMaxWidth` (Settings).
const double kFormMaxWidth = 480;

/// The widest the workout's set dock and its keypad grow, in dp, for the
/// same reason: on a tablet a full-width dock put a stepper's − and + half
/// the screen apart. The keypad over the dock is as wide (Material's sheet
/// default), so their edges meet. Phones are narrower.
const double kDockMaxWidth = 640;

/// Lays children out in as many equal columns as fit [minItemWidth], so card
/// lists become grids on tablets and stay single-column on phones.
class AdaptiveColumns extends StatelessWidget {
  const AdaptiveColumns({
    super.key,
    required this.children,
    this.minItemWidth = 340,
    this.maxColumns = 3,
    this.spacing = AppSpacing.md,
    this.runSpacing = AppSpacing.md,
  });

  final List<Widget> children;
  final double minItemWidth;
  final int maxColumns;
  final double spacing;
  final double runSpacing;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final cols = math.max(
          1, math.min(maxColumns, ((c.maxWidth + spacing) / (minItemWidth + spacing)).floor()));
      if (cols == 1) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) SizedBox(height: runSpacing),
              children[i],
            ],
          ],
        );
      }
      final width = (c.maxWidth - spacing * (cols - 1)) / cols;
      return Wrap(
        spacing: spacing,
        runSpacing: runSpacing,
        children: [for (final w in children) SizedBox(width: width, child: w)],
      );
    });
  }
}

/// Two panes side by side when there's room, stacked otherwise.
class AdaptiveSplit extends StatelessWidget {
  const AdaptiveSplit({
    super.key,
    required this.start,
    required this.end,
    this.breakpoint = 760,
    this.startFlex = 1,
    this.endFlex = 1,
    this.gap = AppSpacing.xl,
  });

  final Widget start;
  final Widget end;
  final double breakpoint;
  final int startFlex;
  final int endFlex;
  final double gap;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      if (c.maxWidth < breakpoint) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [start, end],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: startFlex, child: start),
          SizedBox(width: gap),
          Expanded(flex: endFlex, child: end),
        ],
      );
    });
  }
}
