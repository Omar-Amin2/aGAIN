import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../services/cloud/client_data.dart';
import '../services/coach/client_stats.dart';
import '../state/client_data_store.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../utils/date_grouping.dart';

/// "2/4 workouts this week · Last workout Yesterday": a client's week at a
/// glance, live from [ClientDataStore]. Nothing while it loads.
class ClientWeekLine extends StatefulWidget {
  const ClientWeekLine({super.key, required this.clientUid});

  final String clientUid;

  @override
  State<ClientWeekLine> createState() => _ClientWeekLineState();
}

class _ClientWeekLineState extends State<ClientWeekLine> {
  static const _needs = {
    ClientCollection.sessions,
    ClientCollection.programs,
    ClientCollection.routines,
  };

  late ClientFeed _feed;

  @override
  void initState() {
    super.initState();
    _watch();
  }

  void _watch() {
    _feed = context.read<ClientDataStore>().watch(widget.clientUid, _needs)
      ..addListener(_changed);
  }

  void _unwatch() {
    _feed
      ..removeListener(_changed)
      ..release();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(ClientWeekLine old) {
    super.didUpdateWidget(old);
    if (old.clientUid != widget.clientUid) {
      _unwatch();
      _watch();
    }
  }

  @override
  void dispose() {
    _unwatch();
    super.dispose();
  }

  static String _text(ClientWeek w, DateTime now) {
    final last = w.lastWorkout;
    if (last == null) return tr('No workouts yet');
    final planned = w.planned;
    final week = planned == null
        ? tr('{0} this week', [plural(w.done, 'workout')])
        : tr('{0}/{1} this week', [w.done, plural(planned, 'workout')]);
    return '$week · ${tr('Last workout {0}', [relativeDay(last, now: now)])}';
  }

  @override
  Widget build(BuildContext context) {
    final firstWeekday = context.select<SettingsController, int>(
      (s) => s.weekStart,
    );
    final state = _feed.state;
    final data = _feed.data;
    // Offline before anything loaded would read as "No workouts yet".
    final nothingToShow =
        state == ClientFeedState.loading ||
        state == ClientFeedState.ended ||
        (state == ClientFeedState.offline && data.sessions.isEmpty);
    if (nothingToShow) return const SizedBox.shrink();
    final now = clock.now();
    final week = ClientStats.week(data, now, firstWeekday: firstWeekday);
    return Text(
      _text(week, now),
      style: TextStyle(color: context.palette.textSecondary),
    );
  }
}
