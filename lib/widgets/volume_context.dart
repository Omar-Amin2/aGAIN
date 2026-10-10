import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../services/stats/volume_rules.dart';
import '../state/body_store.dart';
import '../state/library_store.dart';
import '../state/settings_controller.dart';

/// Reading the [VolumeRules] (logging.md §17) the app counts volume by:
/// the library's exercises (tracking, body-weight share, per-dumbbell
/// weights), the Measures body weight and Settings' "Count body weight in
/// volume".
extension VolumeRulesContext on BuildContext {
  /// For build methods: rebuilds when the library, the weigh-ins or the
  /// switch change, so a corrected weigh-in moves every total at once.
  VolumeRules watchVolumeRules() {
    final library = watch<LibraryStore>();
    // Every screen has it under `main`; a widget test may not.
    final body = watch<BodyStore?>();
    final countBodyweight = select<SettingsController, bool>((s) => s.bodyweightInVolume);
    return VolumeRules(
      exercises: library.byId,
      bodyweight: body?.weightTimeline,
      countBodyweight: countBodyweight,
    );
  }

  /// The same rules, read once without listening: for what is worked out
  /// once, as the workout summary is when it opens.
  VolumeRules readVolumeRules() => VolumeRules(
        exercises: read<LibraryStore>().byId,
        bodyweight: read<BodyStore?>()?.weightTimeline,
        countBodyweight: read<SettingsController>().bodyweightInVolume,
      );
}
