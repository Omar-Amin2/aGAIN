import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/settings/connections/connection_block.dart';
import 'package:workout_tracker/screens/settings/connections_settings_page.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/services/health_exporter.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/widgets/plan_with_ai.dart';
import 'package:workout_tracker/widgets/settings_primitives.dart';

import '../support/harness.dart';
import '../support/navigation.dart';

void main() {
  testWidgets('hides Health when device has no health store and keeps Plan with AI available', (tester) async {
    await pumpApp(tester, health: FakeHealthExporter(available: false));
    await openSettingsGroup(tester, SettingsGroup.connections);

    expect(find.text('Available on this device'), findsOneWidget);
    expect(find.text('Connected'), findsNothing);
    expect(find.text('Apple Health'), findsNothing);
    expect(find.text(kPlanWithAiLabel), findsOneWidget);
  });

  testWidgets('moves Apple Health dynamically into Connected when enabled', (tester) async {
    await pumpApp(tester, health: FakeHealthExporter(available: true));
    await openSettingsGroup(tester, SettingsGroup.connections);

    expect(find.text('Connected'), findsNothing);
    expect(find.text('Available on this device'), findsOneWidget);
    expect(find.text('Apple Health'), findsOneWidget);

    await tester.tap(find.text('Apple Health'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save workouts to Apple Health'));
    await tester.pumpAndSettle();

    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.text('Connected'), findsOneWidget);
    expect(find.text('Saving finished workouts'), findsOneWidget);
    expect(find.text('Available on this device'), findsOneWidget);
    expect(find.text(kPlanWithAiLabel), findsOneWidget);
  });

  testWidgets('propagates Health attention warning to Hub and Connections, and clears on resume', (tester) async {
    final health = FakeHealthExporter(available: true, grants: false);
    await pumpApp(tester, health: health, prefs: {HealthExport.enabledKey: true});
    await openSettings(tester);

    final hubRow = find.ancestor(
      of: find.text(SettingsGroup.connections.title),
      matching: find.byType(SettingsRow),
    );
    expect(hubRow, findsOneWidget);
    expect(
      find.descendant(of: hubRow, matching: find.byIcon(Icons.error_outline_rounded)),
      findsOneWidget,
    );

    // Resuming directly on the Settings Hub clears the Hub warning icon too.
    health.grants = true;
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: hubRow, matching: find.byIcon(Icons.error_outline_rounded)),
      findsNothing,
    );

    // Revoking again and reopening Connections restores the warning and clears on resume there too.
    health.grants = false;
    await tester.tap(find.text(SettingsGroup.connections.title));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.error_outline_rounded), findsOneWidget);
    expect(find.text('Access is off in the Health app'), findsOneWidget);
    expect(find.text('Connected'), findsOneWidget);

    health.grants = true;
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.error_outline_rounded), findsNothing);
    expect(find.text('Saving finished workouts'), findsOneWidget);
  });

  testWidgets('renders arbitrary injected ConnectionBlocks dynamically across states', (tester) async {
    final blocks = [
      _FakeBlock(
        id: 'a',
        icon: Icons.bolt_rounded,
        snap: const ConnectionSnapshot(
          available: true,
          status: ConnectionStatus.connected,
          title: 'Strava',
          subtitle: 'Auto-posting workouts',
        ),
      ),
      _FakeBlock(
        id: 'b',
        icon: Icons.watch_rounded,
        snap: const ConnectionSnapshot(
          available: false,
          status: ConnectionStatus.available,
          title: 'Watch',
        ),
      ),
      _FakeBlock(
        id: 'c',
        icon: Icons.scale_rounded,
        snap: const ConnectionSnapshot(
          available: true,
          status: ConnectionStatus.available,
          title: 'Smart Scale',
          subtitle: 'Sync body weight',
        ),
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(AppPalettes.competition),
        home: SettingsPageScaffold(
          title: 'Connections',
          child: ConnectionsSettingsPage(blocks: blocks),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Connected'), findsOneWidget);
    expect(find.text('Strava'), findsOneWidget);
    expect(find.text('Available on this device'), findsOneWidget);
    expect(find.text('Smart Scale'), findsOneWidget);
    expect(find.text('Watch'), findsNothing);
  });
}

class _FakeBlock extends ConnectionBlock {
  const _FakeBlock({required this.id, required this.icon, required this.snap});

  @override
  final String id;

  @override
  final IconData icon;

  final ConnectionSnapshot snap;

  @override
  ConnectionSnapshot snapshot(BuildContext context) => snap;

  @override
  Future<void> open(BuildContext context) async {}
}
