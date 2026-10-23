import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/app_info.dart';
import '../l10n/l10n.dart';
import '../services/app_update.dart';
import '../state/live_workout.dart';
import '../state/training_profile.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'buttons.dart';
import 'glass.dart';

/// Asks for an update when Remote Config says there is one ([AppUpdateCheck],
/// owner, 23 Oct: "a custom update modal … with also a least version"):
/// after launch, and again on coming back to the app (at most every
/// [recheckAfter]).
///
/// It never interrupts a workout: with one on screen or kept, the modal
/// waits for it to end. The optional one waits for Home too (not over
/// Welcome or onboarding); the required one doesn't.
///
/// Without an [AppUpdateCheck] (tests, by default) it does nothing.
class UpdatePrompter extends StatefulWidget {
  const UpdatePrompter({super.key, required this.child});

  final Widget child;

  static const recheckAfter = Duration(minutes: 30);

  @override
  State<UpdatePrompter> createState() => _UpdatePrompterState();
}

class _UpdatePrompterState extends State<UpdatePrompter> with WidgetsBindingObserver {
  DateTime? _checkedAt;
  UpdateOffer? _pending;
  bool _showing = false;
  Listenable? _waitingOn;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_check()));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _waitingOn?.removeListener(_showWhenFree);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    final at = _checkedAt;
    if (at == null || DateTime.now().difference(at) >= UpdatePrompter.recheckAfter) unawaited(_check());
  }

  Future<void> _check() async {
    final checker = context.read<AppUpdateCheck?>();
    if (checker == null || _showing) return;
    _checkedAt = DateTime.now();
    final offer = await checker.check();
    if (!mounted || offer == null) return;
    _pending = offer;
    _showWhenFree();
  }

  /// Shows [_pending] now, or once what holds it back changes.
  void _showWhenFree() {
    final offer = _pending;
    if (!mounted || offer == null || _showing) return;
    _waitingOn?.removeListener(_showWhenFree);
    _waitingOn = null;
    final live = context.read<LiveWorkout?>();
    if (live != null && (live.onScreen || live.keeping)) {
      _wait(live.changes);
      return;
    }
    final training = context.read<TrainingProfile>();
    if (offer.need == UpdateNeed.optional && !training.isOnboarded) {
      _wait(training);
      return;
    }
    unawaited(_show(offer));
  }

  void _wait(Listenable on) {
    _waitingOn = on..addListener(_showWhenFree);
  }

  Future<void> _show(UpdateOffer offer) async {
    _showing = true;
    _pending = null;
    final checker = context.read<AppUpdateCheck>();
    await showUpdateModal(context, offer, onLater: () => checker.snooze(offer.version));
    _showing = false;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The update modal for [offer]. Optional: "Update" and "Not now" (which
/// calls [onLater]), and Back or a tap outside close it as "Not now".
/// Required: only "Update", and nothing closes it; the store opens over it
/// and it is still there on coming back, until the update is installed.
Future<void> showUpdateModal(BuildContext context, UpdateOffer offer, {Future<void> Function()? onLater}) async {
  final optional = offer.need == UpdateNeed.optional;
  final closed = await showDialog<bool>(
    context: context,
    barrierDismissible: optional,
    barrierColor: Colors.black54,
    builder: (_) => PopScope(canPop: optional, child: UpdateModal(offer: offer)),
  );
  // Anything but "Update" (Not now, Back, a tap outside) is "Not now".
  if (optional && closed != true) await onLater?.call();
}

class UpdateModal extends StatelessWidget {
  const UpdateModal({super.key, required this.offer});

  final UpdateOffer offer;

  static String get storeName => defaultTargetPlatform == TargetPlatform.iOS ? 'App Store' : 'Google Play';

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final optional = offer.need == UpdateNeed.optional;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl, vertical: AppSpacing.xl),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: GlassPanel(
          strong: true,
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(color: p.accent, shape: BoxShape.circle),
                    child: Icon(Icons.system_update_rounded, color: p.onAccent, size: 28),
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                Semantics(
                  header: true,
                  child: Text(
                    optional ? tr('A new version is ready') : tr('Update to keep going'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 20),
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  optional
                      ? tr('{0} {1} is on {2}. Update for the latest fixes and features.',
                          [AppInfo.name, offer.version.name, storeName])
                      : tr('This version of {0} is no longer supported. Update to {1} to keep training. Your workouts stay on this phone.',
                          [AppInfo.name, offer.version.name]),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: p.textSecondary),
                ),
                if (offer.notes.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.lg),
                  Container(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    decoration: BoxDecoration(color: p.rowAlt, borderRadius: BorderRadius.circular(AppRadii.md)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tr("What's new"), style: const TextStyle(fontWeight: FontWeight.w700)),
                        const SizedBox(height: AppSpacing.xs),
                        Text(offer.notes, style: TextStyle(color: p.textSecondary)),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.xl),
                PrimaryButton(
                  label: tr('Update'),
                  icon: Icons.system_update_rounded,
                  wrap: true,
                  onPressed: () {
                    // The required one stays: coming back without the
                    // update finds it again.
                    if (optional) Navigator.of(context).pop(true);
                    unawaited(AppStorePage.open());
                  },
                ),
                if (optional) ...[
                  const SizedBox(height: AppSpacing.sm),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: Text(tr('Not now')),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
