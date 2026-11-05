// A screen over the shell asks for a tab (coach-3 T6): the shell shows it, once.
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routines_screen.dart';
import 'package:workout_tracker/state/shell_tabs.dart';
import 'package:provider/provider.dart';

import '../support/harness.dart';

void main() {
  test('take() gives the tab asked for once', () {
    final tabs = ShellTabs();
    expect(tabs.take(), isNull);
    tabs.show(AppTab.progress);
    expect(tabs.take(), AppTab.progress);
    expect(tabs.take(), isNull);
  });

  testWidgets('the shell selects the tab asked for, once', (tester) async {
    await pumpApp(tester);
    final shell = tester.element(find.byType(HomeScreen));
    MainShell.goTo(shell, AppTab.routines);
    await tester.pumpAndSettle();
    expect(find.byType(RoutinesScreen).hitTestable(), findsOneWidget);
    expect(find.byType(HomeScreen).hitTestable(), findsNothing);

    final tabs = shell.read<ShellTabs>();
    tabs.show(AppTab.home);
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen).hitTestable(), findsOneWidget);
    expect(tabs.take(), isNull, reason: 'the shell took it');
  });
}
