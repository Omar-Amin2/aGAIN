import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../models/feature.dart';
import '../state/training_profile.dart';

/// Reading a [Feature] from the [TrainingProfile] above (roadmap §4.3).
extension FeatureContext on BuildContext {
  /// Whether [f] shows, for build methods: the widget rebuilds when it
  /// flips (a level change, or an override in Training settings), and only
  /// then.
  bool feature(Feature f) => select<TrainingProfile, bool>((t) => t.isOn(f));

  /// Whether [f] shows right now, for callbacks: no rebuild follows.
  bool featureNow(Feature f) => read<TrainingProfile>().isOn(f);
}

/// [child] while [feature] shows, otherwise [fallback] (nothing by
/// default). Hidden doesn't mean deleted (roadmap §4.1): a control whose
/// value isn't the default should pass a read-only [fallback] rather than
/// vanish.
class FeatureGate extends StatelessWidget {
  const FeatureGate({
    super.key,
    required this.feature,
    required this.child,
    this.fallback = const SizedBox.shrink(),
  });

  final Feature feature;
  final Widget child;
  final Widget fallback;

  @override
  Widget build(BuildContext context) => context.feature(feature) ? child : fallback;
}
