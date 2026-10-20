import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../config/app_info.dart';
import '../config/pro_features.dart';
import '../models/exercise.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'app_wordmark.dart';
import 'common.dart';
import 'muscle_grid.dart';
import '../l10n/l10n.dart';

/// The pieces the Pro screen and the Pro sheets share (owner, 20 Oct, from
/// Hevy's paywall: "looks cool and inviting"): the wordmark, the hero, the
/// highlights one at a time, and the line on who pays for the app.

/// A highlight's icon ([ProHighlights]).
IconData proFeatureIcon(ProFeature f) => switch (f) {
  ProFeature.periodizedBlocks => Icons.view_week_rounded,
  ProFeature.insightsPlus => Icons.insights_rounded,
  ProFeature.gymProfiles => Icons.fitness_center_rounded,
  ProFeature.themes => Icons.palette_outlined,
  ProFeature.aiConnect => Icons.auto_awesome_rounded,
};

/// The app's wordmark ([AppWordmark]) and a large PRO tag, centred: the screen's name, as Hevy's
/// "HEVY PRO".
class ProWordmark extends StatelessWidget {
  const ProWordmark({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      label: '${AppInfo.name} ${tr('Pro')}',
      header: true,
      excludeSemantics: true,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const AppWordmark(size: 30),
          const SizedBox(width: AppSpacing.sm),
          DecoratedBox(
            decoration: BoxDecoration(
              color: p.proTagFill,
              border: Border.all(color: p.proTagEdge),
              borderRadius: BorderRadius.circular(AppRadii.pill),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              child: Text(
                tr('PRO'),
                style: TextStyle(
                  color: p.proTagText,
                  fontSize: 15,
                  height: 1.2,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.2,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Three of the app's lifters, each with a muscle group in its plate
/// colour, on a line that climbs left to right: progress, in the app's own
/// art. Decoration only: screen readers skip it.
class ProHero extends StatelessWidget {
  const ProHero({super.key, this.height = 150});

  final double height;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final small = height * 0.56;
    final big = height * 0.76;
    Widget lifter(String group, double size) => Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: p.cardSurface,
            border: Border.all(color: p.textPrimary.withValues(alpha: 0.12)),
            boxShadow: p.floatShadow,
          ),
          alignment: Alignment.center,
          child: MuscleArt(group: group, size: size * 0.86),
        );
    return ExcludeSemantics(
      child: SizedBox(
        height: height,
        child: Directionality(
          // The line climbs left to right in Arabic too: a chart's time
          // axis, as the app's charts draw it.
          textDirection: TextDirection.ltr,
          child: LayoutBuilder(
            builder: (context, c) {
              final w = math.min(c.maxWidth, height * 2.6);
              return Center(
                child: SizedBox(
                  width: w,
                  height: height,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Positioned.fill(child: CustomPaint(painter: _ClimbPainter(p.accentLarge))),
                      PositionedDirectional(start: w * 0.06, top: height * 0.30, child: lifter(MuscleGroups.legs, small)),
                      PositionedDirectional(end: w * 0.06, top: height * 0.06, child: lifter(MuscleGroups.shoulders, small)),
                      Positioned(top: height * 0.12, child: lifter(MuscleGroups.chest, big)),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// The climbing line under [ProHero]'s lifters, with a dot at each step.
class _ClimbPainter extends CustomPainter {
  const _ClimbPainter(this.color);
  final Color color;

  static const _steps = [
    Offset(0.0, 0.86),
    Offset(0.12, 0.80),
    Offset(0.24, 0.84),
    Offset(0.40, 0.62),
    Offset(0.60, 0.58),
    Offset(0.76, 0.40),
    Offset(0.88, 0.30),
    Offset(1.0, 0.20),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final points = [for (final s in _steps) Offset(s.dx * size.width, s.dy * size.height)];
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (final pt in points.skip(1)) {
      path.lineTo(pt.dx, pt.dy);
    }
    final fade = LinearGradient(colors: [color.withValues(alpha: 0), color, color, color.withValues(alpha: 0)], stops: const [0, 0.2, 0.8, 1])
        .createShader(Offset.zero & size);
    canvas.drawPath(
      path,
      Paint()
        ..shader = fade
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeJoin = StrokeJoin.round,
    );
    final dot = Paint()..color = color;
    for (final pt in points.sublist(1, points.length - 1)) {
      canvas.drawCircle(pt, 4, dot);
    }
  }

  @override
  bool shouldRepaint(_ClimbPainter old) => old.color != color;
}

/// [ProHighlights] one at a time, a swipe or a dot to the next, moving on
/// by itself every few seconds until the lifter swipes (not with Reduce
/// Motion). Above 130% text, where a fixed height would cut them, the
/// three as rows instead.
class ProFeatureCarousel extends StatefulWidget {
  const ProFeatureCarousel({super.key});

  @override
  State<ProFeatureCarousel> createState() => _ProFeatureCarouselState();
}

class _ProFeatureCarouselState extends State<ProFeatureCarousel> {
  final _pages = PageController();
  var _page = 0;
  Timer? _timer;

  static const _every = Duration(seconds: 4);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _timer?.cancel();
    _timer = MediaQuery.disableAnimationsOf(context) ? null : Timer.periodic(_every, (_) => _next());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pages.dispose();
    super.dispose();
  }

  void _next() {
    if (!mounted || !_pages.hasClients || !TickerMode.valuesOf(context).enabled) return;
    final next = (_page + 1) % ProHighlights.rows.length;
    _pages.animateToPage(next, duration: const Duration(milliseconds: 450), curve: Curves.easeInOutCubic);
  }

  void _go(int i) {
    _timer?.cancel();
    if (MediaQuery.disableAnimationsOf(context)) {
      _pages.jumpToPage(i);
    } else {
      _pages.animateToPage(i, duration: const Duration(milliseconds: 300), curve: Curves.easeOutCubic);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (isLargeText(context)) return const _HighlightRows();
    final p = context.palette;
    final rows = ProHighlights.rows;
    return LayoutBuilder(builder: (context, c) {
      // As tall as the tallest page, so none is cut and nothing jumps.
      final textWidth = c.maxWidth - 2 * AppSpacing.lg;
      double heightOf(String text, TextStyle style) {
        final painter = TextPainter(
          // The style the Text gets: the theme's font and its own on top.
          text: TextSpan(text: text, style: DefaultTextStyle.of(context).style.merge(style)),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          textAlign: TextAlign.center,
        )..layout(maxWidth: textWidth);
        final h = painter.height;
        painter.dispose();
        return h;
      }

      final titleStyle = TextStyle(color: p.textPrimary, fontSize: 19, fontWeight: FontWeight.w700);
      final detailStyle = TextStyle(color: p.textSecondary, fontSize: 15, height: 1.35);
      final height = 48 +
          AppSpacing.md +
          rows.map((r) => heightOf(tr(r.$2), titleStyle) + 4 + heightOf(tr(r.$3), detailStyle)).reduce(math.max);
      return Column(
        children: [
          SizedBox(
            height: height,
            child: NotificationListener<UserScrollNotification>(
              // The lifter's own swipe: the pages stay where they put them.
              onNotification: (_) {
                _timer?.cancel();
                return false;
              },
              child: PageView(
                controller: _pages,
                onPageChanged: (i) => setState(() => _page = i),
                children: [
                  for (final (feature, title, detail) in rows)
                    MergeSemantics(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                        child: Column(
                          children: [
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color: p.accentLarge.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(AppRadii.md),
                              ),
                              child: SizedBox.square(
                                dimension: 48,
                                child: Icon(proFeatureIcon(feature), size: 26, color: p.accentLarge),
                              ),
                            ),
                            const SizedBox(height: AppSpacing.md),
                            Text(tr(title), textAlign: TextAlign.center, style: titleStyle),
                            const SizedBox(height: 4),
                            Text(tr(detail), textAlign: TextAlign.center, style: detailStyle),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < rows.length; i++)
                Semantics(
                  button: true,
                  selected: i == _page,
                  label: tr('{0} of {1}', ['${i + 1}', '${rows.length}']),
                  child: InkResponse(
                    onTap: () => _go(i),
                    radius: 18,
                    child: SizedBox(
                      width: 28,
                      height: 28,
                      child: Center(
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          width: i == _page ? 18 : 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: i == _page ? p.accentLarge : p.textTertiary.withValues(alpha: 0.5),
                            borderRadius: BorderRadius.circular(AppRadii.pill),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      );
    });
  }
}

/// [ProHighlights] as rows, each with its icon: the carousel at large text.
class _HighlightRows extends StatelessWidget {
  const _HighlightRows();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, (feature, title, detail)) in ProHighlights.rows.indexed) ...[
          if (i > 0) const SizedBox(height: AppSpacing.md),
          MergeSemantics(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: p.accentLarge.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(AppRadii.md),
                  ),
                  child: SizedBox.square(
                    dimension: 40,
                    child: Icon(proFeatureIcon(feature), size: 22, color: p.accentLarge),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tr(title), style: TextStyle(color: p.textPrimary, fontSize: 16, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text(tr(detail), style: TextStyle(color: p.textSecondary, fontSize: 13.5, height: 1.3)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// Who pays for the app (owner, 20 Oct): Pro, and nothing else. Not a
/// promise that what's free stays free ([FreePromise.intro] says what
/// happens if it doesn't).
class ProPledge extends StatelessWidget {
  const ProPledge({super.key});

  static const line = 'No ads. No investors. Just Pro.';
  static const detail = '{0} is made by one person, and Pro is what pays for it.';

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return MergeSemantics(
      child: Column(
        children: [
          Text(
            tr(line),
            textAlign: TextAlign.center,
            style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700, fontSize: 15, height: 1.35),
          ),
          const SizedBox(height: 2),
          Text(
            tr(detail, [AppInfo.name]),
            textAlign: TextAlign.center,
            style: TextStyle(color: p.textSecondary, fontSize: 13, height: 1.35),
          ),
        ],
      ),
    );
  }
}
