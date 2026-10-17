import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../state/active_session_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/date_grouping.dart';
import '../../utils/set_format.dart';
import '../../utils/units.dart';
import '../buttons.dart';
import '../common.dart';
import '../../l10n/l10n.dart';

/// Rebuilds [builder] every second, so a running clock ticks without the
/// rest of the screen rebuilding.
class TickingBuilder extends StatefulWidget {
  const TickingBuilder({super.key, required this.builder});
  final WidgetBuilder builder;

  @override
  State<TickingBuilder> createState() => _TickingBuilderState();
}

class _TickingBuilderState extends State<TickingBuilder> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

/// [seconds] as a screen reader says it: "24 minutes 13 seconds", "1 hour
/// 5 minutes".
String spokenDuration(int seconds) {
  // Counted in the app's language (Arabic has its dual and 3–10 plural).
  String unit(int n, String word) => plural(n, word);
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  final s = seconds % 60;
  if (h > 0) return m == 0 ? unit(h, 'hour') : '${unit(h, 'hour')} ${unit(m, 'minute')}';
  if (m > 0) return s == 0 ? unit(m, 'minute') : '${unit(m, 'minute')} ${unit(s, 'second')}';
  return unit(s, 'second');
}


/// "Paused · 4:12" with Resume, in the bottom glass above the dock while the
/// workout is paused. It sits there rather than under the header so the
/// set table never moves when it comes or goes: a lifter coming back taps
/// ✓ on a row, the workout resumes, and the next row is still where it was.
///
/// At large text (over 150%) it keeps to one line, so the table stays in
/// view on a small phone: the hint goes (screen readers still hear it) and
/// Resume shows its icon only.
class PausedBanner extends StatelessWidget {
  const PausedBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final c = context.read<ActiveSessionController>();
    final large = MediaQuery.textScalerOf(context).scale(10) > 15;
    return Row(
      children: [
        Icon(Icons.pause_circle_filled_rounded, color: p.accent, size: 28),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: TickingBuilder(
            builder: (_) {
              final paused = c.openPauseSeconds;
              return Semantics(
                label: tr('Workout paused for {0}. Logging a set resumes it.', [spokenDuration(paused)]),
                excludeSemantics: true,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr('Paused · {0}', [formatClock(paused)]),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: p.textPrimary,
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        )),
                    if (!large)
                      Text(tr('Logging a set resumes the clock.'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: p.textSecondary, fontSize: 12.5)),
                  ],
                ),
              );
            },
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        _TonalButton(
          label: large ? null : tr('Resume'),
          semanticLabel: tr('Resume workout'),
          icon: Icons.play_arrow_rounded,
          onPressed: c.resumeFromPause,
        ),
      ],
    );
  }
}

/// The start a time picked in the Duration sheet means: that time today,
/// or yesterday when the workout already began yesterday (it crossed
/// midnight) and the time is still to come today. A time later than now on
/// a workout that began today stays in the future, so
/// [ActiveSessionController.changeStart] turns it down rather than move
/// the start back a whole day (a 24-hour workout).
DateTime startFromPickedTime(TimeOfDay picked, {required DateTime startedAt, required DateTime now}) {
  final today = DateTime(now.year, now.month, now.day, picked.hour, picked.minute);
  final crossedMidnight = DateUtils.dateOnly(startedAt).isBefore(DateUtils.dateOnly(now));
  if (!today.isAfter(now) || !crossedMidnight) return today;
  return DateTime(now.year, now.month, now.day - 1, picked.hour, picked.minute);
}

/// The Duration sheet (Hevy's, H12): the active time, when the workout
/// started (editable), and Pause / Resume. Tapping the header's duration
/// opens it.
Future<void> showDurationSheet(BuildContext context, ActiveSessionController c) => showGlassSheet<void>(
      context,
      builder: (_) => ChangeNotifierProvider.value(value: c, child: const _DurationSheet()),
    );

class _DurationSheet extends StatefulWidget {
  const _DurationSheet();

  @override
  State<_DurationSheet> createState() => _DurationSheetState();
}

class _DurationSheetState extends State<_DurationSheet> {
  String? _error;

  Future<void> _pickStart() async {
    final c = context.read<ActiveSessionController>();
    final initial = TimeOfDay.fromDateTime(c.startedAt);
    final picked = await showTimePicker(
      context: context,
      initialTime: initial,
      helpText: tr('Workout started at'),
    );
    if (picked == null || picked == initial || !mounted) return;
    final error = await c.changeStart(startFromPickedTime(picked, startedAt: c.startedAt, now: clock.now()));
    if (mounted) setState(() => _error = error);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final c = context.watch<ActiveSessionController>();
    final paused = c.isPaused;
    final time = MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(c.startedAt),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    // The day too, once it isn't today, so a start a day back never reads
    // like this morning's.
    // By the calendar: relativeDay's word is Arabic in Arabic.
    final now = clock.now();
    final started =
        calendarDaysBetween(c.startedAt, now) == 0 ? time : '${relativeDay(c.startedAt, now: now)} $time';
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Duration'), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(tr('Time working out. Pauses and long time away don\'t count.'), style: context.secondaryText),
          const SizedBox(height: AppSpacing.lg),
          TickingBuilder(builder: (_) {
            final active = c.activeSeconds;
            final off = c.pausedSecondsNow;
            return Semantics(
              label: [tr('Active time {0}', [spokenDuration(active)]), if (paused) tr('paused')].join(listComma),
              excludeSemantics: true,
              child: Column(
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(formatClock(active),
                        style: AppType.numeral(44, color: paused ? p.textSecondary : p.accentText)),
                  ),
                  if (off > 0)
                    Text(
                      tr('{0} paused or away, not counted', [formatDuration(off)]),
                      textAlign: TextAlign.center,
                      style: context.secondaryText,
                    ),
                ],
              ),
            );
          }),
          // A past workout's start is asked at its finish (F59): this row's
          // rules (not after now, nor after the first set) are about today's
          // clock, and a past workout's start is another day's.
          if (c.loggedFor == null) ...[
            const SizedBox(height: AppSpacing.lg),
            Semantics(
              button: true,
              label: tr('Started at {0}. Change', [started]),
              onTap: _pickStart,
              excludeSemantics: true,
              child: InkWell(
                onTap: _pickStart,
                borderRadius: BorderRadius.circular(AppRadii.sm),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Row(
                    children: [
                      Icon(Icons.schedule_rounded, color: p.accent, size: 20),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(child: Text(tr('Started at'), style: TextStyle(fontWeight: FontWeight.w600))),
                      Text(started,
                          style: TextStyle(
                            color: p.textPrimary,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          )),
                      Icon(Icons.chevron_right_rounded, color: p.textSecondary),
                    ],
                  ),
                ),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: AppSpacing.sm),
              InlineError(_error!),
            ],
          ],
          const SizedBox(height: AppSpacing.lg),
          GlassButton(
            label: paused ? tr('Resume workout') : tr('Pause workout'),
            icon: paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
            expand: true,
            height: 52,
            onPressed: paused ? c.resumeFromPause : c.pause,
          ),
        ],
      ),
    );
  }
}

/// A tonal 48 dp button for chrome: the dock's Log stays the one red on
/// screen (§7.1).
class _TonalButton extends StatelessWidget {
  const _TonalButton({
    required this.label,
    required this.semanticLabel,
    required this.icon,
    required this.onPressed,
  });

  /// Null shows the icon only.
  final String? label;
  final String semanticLabel;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final style = FilledButton.styleFrom(
      backgroundColor: p.glassFillStrong,
      foregroundColor: p.textPrimary,
      minimumSize: const Size.square(48),
      padding: EdgeInsets.symmetric(horizontal: label == null ? 0 : 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.md)),
      side: BorderSide(color: p.selectionEdge),
    );
    final text = label;
    return Semantics(
      button: true,
      label: semanticLabel,
      onTap: onPressed,
      excludeSemantics: true,
      child: text == null
          ? FilledButton.tonal(onPressed: onPressed, style: style, child: Icon(icon, size: 24))
          : FilledButton.tonalIcon(
              onPressed: onPressed,
              icon: Icon(icon, size: 20),
              label: Text(text, style: const TextStyle(fontWeight: FontWeight.w700)),
              style: style,
            ),
    );
  }
}
