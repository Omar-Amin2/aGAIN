import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/feature.dart';
import 'package:workout_tracker/state/training_profile.dart';
import 'package:workout_tracker/widgets/feature_gate.dart';

/// Shows whether [feature] is on, counting its builds.
class _Probe extends StatelessWidget {
  const _Probe(this.feature, this.builds);

  final Feature feature;
  final List<bool> builds;

  @override
  Widget build(BuildContext context) {
    final on = context.feature(feature);
    builds.add(on);
    return Text('${feature.name}: $on');
  }
}

/// Reads [Feature.restControls] only when tapped.
class _Callback extends StatelessWidget {
  const _Callback(this.taps, this.builds);

  final List<bool> taps;
  final List<void> builds;

  @override
  Widget build(BuildContext context) {
    builds.add(null);
    return TextButton(
      onPressed: () => taps.add(context.featureNow(Feature.restControls)),
      child: const Text('Read'),
    );
  }
}

void main() {
  late TrainingProfile training;

  Future<void> pump(WidgetTester tester, Widget child, [Map<String, Object> prefs = const {}]) async {
    SharedPreferences.setMockInitialValues(prefs);
    training = TrainingProfile(await SharedPreferences.getInstance());
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: training,
      child: MaterialApp(home: Scaffold(body: Column(children: [child]))),
    ));
  }

  testWidgets('context.feature rebuilds when its flag flips, and only then', (tester) async {
    final builds = <bool>[];
    await pump(tester, _Probe(Feature.restControls, builds));
    expect(find.text('restControls: true'), findsOneWidget, reason: 'no level: Intermediate');
    expect(builds, [true]);

    await training.setLevel(ExperienceLevel.beginner);
    await tester.pump();
    expect(find.text('restControls: false'), findsOneWidget);
    expect(builds, [true, false]);

    // Changes that leave this flag as it is: no rebuild.
    await training.setFlag(Feature.formCues, false);
    await training.setRest(compound: 150);
    await training.setLevel(ExperienceLevel.beginner);
    await tester.pump();
    expect(builds, [true, false]);

    await training.setFlag(Feature.restControls, true);
    await tester.pump();
    expect(find.text('restControls: true'), findsOneWidget, reason: "the override beats Beginner's preset");

    await training.resetOverrides();
    await tester.pump();
    expect(find.text('restControls: false'), findsOneWidget);
    expect(builds, [true, false, true, false]);
  });

  testWidgets('context.featureNow reads the current value without subscribing', (tester) async {
    final taps = <bool>[];
    final builds = <void>[];
    await pump(tester, _Callback(taps, builds));
    await tester.tap(find.text('Read'));
    await training.setFlag(Feature.restControls, false);
    await tester.pump();
    await tester.tap(find.text('Read'));
    expect(taps, [true, false]);
    expect(builds, hasLength(1), reason: 'a read, not a select');
  });

  testWidgets('FeatureGate shows the child while on, the fallback (or nothing) while off',
      (tester) async {
    await pump(
      tester,
      const FeatureGate(
        feature: Feature.strengthCharts,
        fallback: Text('Best sets'),
        child: Text('e1RM chart'),
      ),
      {'training.level': 'advanced'},
    );
    expect(find.text('e1RM chart'), findsOneWidget);
    expect(find.text('Best sets'), findsNothing);

    await training.setFlag(Feature.strengthCharts, false);
    await tester.pump();
    expect(find.text('e1RM chart'), findsNothing);
    expect(find.text('Best sets'), findsOneWidget);

    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: training,
      child: const MaterialApp(
        home: FeatureGate(feature: Feature.strengthCharts, child: Text('e1RM chart')),
      ),
    ));
    expect(find.text('e1RM chart'), findsNothing);
    expect(find.byType(SizedBox), findsWidgets, reason: 'nothing by default');

    await training.setLevel(ExperienceLevel.intermediate);
    await tester.pump();
    expect(find.text('e1RM chart'), findsNothing, reason: 'the override outlives the level change');
    await training.setFlag(Feature.strengthCharts, true);
    await tester.pump();
    expect(find.text('e1RM chart'), findsOneWidget);
    expect(training.overrides, isEmpty, reason: 'back to the Intermediate preset: no key');
  });
}
