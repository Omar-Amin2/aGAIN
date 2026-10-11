import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/workout_session.dart';
import '../screens/workout_launcher.dart';
import '../services/live_activity_service.dart';
import '../state/history_store.dart';
import '../state/live_workout.dart';

/// Opens the workout whose iOS lock-screen card was tapped (the Live
/// Activity's `widgetURL`, [LiveActivityService.links]): the app comes to
/// the front on what it showed, and when that is the tabs the workout opens
/// over them, as Home's banner opens it (minimised, or closed since).
///
/// Nothing more happens when the workout's screen is already up, when
/// something else covers the tabs (a pushed page, a sheet: the lifter's
/// place there is kept), or when the card's workout is no longer open (a
/// card left from before it was finished).
///
/// It sits in `AppGate`, the first route, for the app's whole run, so it
/// also sees the tap that launched the app.
class LiveActivityLinks extends StatefulWidget {
  const LiveActivityLinks({super.key, required this.child});

  final Widget child;

  @override
  State<LiveActivityLinks> createState() => _LiveActivityLinksState();
}

class _LiveActivityLinksState extends State<LiveActivityLinks> {
  StreamSubscription<String>? _sub;

  @override
  void initState() {
    super.initState();
    final service = context.read<LiveActivityService?>();
    if (service == null) return;
    _sub = service.links.listen(_open);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final first = await service.takeLink();
      if (first != null && mounted) _open(first);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _open(String sessionId) {
    if (!mounted) return;
    final live = context.read<LiveWorkout?>();
    if (live?.onScreen ?? false) return;
    if (!(ModalRoute.isCurrentOf(context) ?? true)) return;
    final WorkoutSession? session = live?.minimised(sessionId)?.session ??
        context.read<HistoryStore>().inProgress.where((s) => s.id == sessionId).firstOrNull;
    if (session == null) return;
    unawaited(resumeWorkout(context, session));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
