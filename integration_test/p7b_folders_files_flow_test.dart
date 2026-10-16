// P7 (rest, part 2) walked through the real app on a simulator or phone, in
// dark and then light mode: the Routines tab's folders (the header's New
// folder, a refused name, an empty folder's dashed tile, Add routine, a
// folder's ⋯ with Reorder folders, Rename and Share, a routine's ⋯ › Move to
// folder, Hevy's long-press drag onto another folder, Delete folder with Undo); files
// opened from another app through the real `workout_tracker/open_file`
// channel (a `.wtroutine` and a `.wtbackup` the host opens with
// `xcrun simctl openurl`, the backup waiting while a workout is up); a file
// that is neither and one that couldn't be read (handed to Dart as the
// platform hands them); the drawer's Send feedback; and the "Restore from a
// backup" / [Import from Strong or Hevy] entry points on Welcome and the
// onboarding plan pages. On an install with the demo data:
//
//   flutter test integration_test/p7b_folders_files_flow_test.dart \
//     --dart-define=DEMO_DATA=true --dart-define=P7B_SHOTS=true -d <simulator>
//
// Each step prints "P7B ✓ <step>". With P7B_SHOTS it stops at each screen
// worth a screenshot: it prints "P7B SHOT <name>" and waits (up to 60 s) for
// a file of that name in the app's Documents/p7b_shots folder, which the host
// writes once it has taken the screenshot. "P7B OPEN <name>" asks the host to
// open Documents/p7b_shots/files/<name> in the app as another app would
// (`xcrun simctl openurl <udid> file://…`, from a copy outside the app).
// Before each pass it prints "P7B MODE <dark|light>". Without P7B_SHOTS the
// steps that need the host (the opened files) are skipped.
//
// What it changes is put back: the folders it makes are deleted, Leg Day
// goes back to My routines, the collapse state, the theme and the
// preferences it touches are restored, the workout it starts is discarded,
// and nothing opened is added or restored.
//
// Note: `flutter test` on a device uninstalls the app when the run ends.
import 'dart:io';

import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/config/app_info.dart';
import 'package:workout_tracker/db/demo_seeder.dart';
import 'package:workout_tracker/main.dart' as app;
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/backup_screen.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/screens/import/workout_import_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/onboarding/plan_preview_page.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/screens/welcome_screen.dart';
import 'package:workout_tracker/services/backup/backup_service.dart';
import 'package:workout_tracker/services/install_marker.dart';
import 'package:workout_tracker/services/opened_files.dart';
import 'package:workout_tracker/services/routine_sections.dart';
import 'package:workout_tracker/services/routine_share.dart';
import 'package:workout_tracker/state/library_store.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/state/routine_sections_store.dart';
import 'package:workout_tracker/state/routine_store.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/adaptive.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/help_links.dart';
import 'package:workout_tracker/widgets/workout_bar.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';

const _shots = bool.fromEnvironment('P7B_SHOTS');
const _upper = DemoSeeder.upperFolder;
const _legs = 'Leg Day';

late WidgetTester _t;
late Directory _acks;

Future<void> _pumpFor(Duration d) async {
  final end = DateTime.now().add(d);
  while (DateTime.now().isBefore(end)) {
    await _t.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _settle([Duration atLeast = const Duration(milliseconds: 600)]) async {
  await _pumpFor(atLeast);
  final end = DateTime.now().add(const Duration(seconds: 5));
  while (SchedulerBinding.instance.transientCallbackCount > 0 && DateTime.now().isBefore(end)) {
    await _t.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _waitFor(Finder f, {Duration timeout = const Duration(seconds: 20)}) async {
  final end = DateTime.now().add(timeout);
  while (f.evaluate().isEmpty) {
    if (DateTime.now().isAfter(end)) fail('Timed out waiting for $f');
    await _t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _waitGone(Finder f, {Duration timeout = const Duration(seconds: 20)}) async {
  final end = DateTime.now().add(timeout);
  while (f.evaluate().isNotEmpty) {
    if (DateTime.now().isAfter(end)) fail('Timed out waiting for $f to go');
    await _t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _tap(Finder f) async {
  await _t.ensureVisible(f.first);
  await _t.pump();
  await _t.tap(f.first);
  await _settle();
}

Future<void> _tapInPlace(Finder f) async {
  await _t.tap(f.first);
  await _settle();
}

/// Closes the route on top, as the system back gesture does.
Future<void> _back() async {
  final nav = _t.state<NavigatorState>(find.byType(Navigator).last);
  await nav.maybePop();
  await _settle();
}

Future<void> _step(String name, Future<void> Function() body) async {
  debugPrint('P7B ▶ $name');
  await body();
  debugPrint('P7B ✓ $name');
}

Future<void> _shot(String name) async {
  if (!_shots) return;
  await _settle(const Duration(milliseconds: 400));
  final ack = File('${_acks.path}/$name');
  if (ack.existsSync()) ack.deleteSync();
  debugPrint('P7B SHOT $name');
  final end = DateTime.now().add(const Duration(seconds: 60));
  while (!ack.existsSync()) {
    if (DateTime.now().isAfter(end)) fail('No screenshot taken for $name');
    await _t.pump(const Duration(milliseconds: 50));
  }
}

/// Asks the host to open [bytes], named [name], in the app as Files or a
/// chat app would.
Future<void> _openFromAnotherApp(String name, List<int> bytes) async {
  final files = Directory('${_acks.path}/files')..createSync(recursive: true);
  File('${files.path}/$name').writeAsBytesSync(bytes, flush: true);
  debugPrint('P7B OPEN $name');
}

/// Hands Dart a file as the platform's channel does (`openFile`).
Future<void> _platformSends(Map<String, Object?> file) async {
  final message = const StandardMethodCodec()
      .encodeMethodCall(MethodCall(PlatformOpenedFiles.openMethod, file));
  await _t.binding.defaultBinaryMessenger
      .handlePlatformMessage(PlatformOpenedFiles.channel.name, message, (_) {});
  await _settle();
}

BuildContext get _shell => _t.element(find.byType(MainShell));
late SettingsController _settings;
late RoutineStore _routines;
late RoutineSectionsStore _sections;

Future<void> _tab(String label) =>
    _tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text(label)));

Finder _routineCard(String name) => find.ancestor(
      of: find.text(name),
      matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == '_RoutineCard'),
    );

Finder get _routinesList => find
    .ancestor(of: find.byType(SliverMainAxisGroup).first, matching: find.byType(Scrollable))
    .first;

Future<void> _toTop() async {
  for (var i = 0; i < 3; i++) {
    await _t.drag(_routinesList, const Offset(0, 1500));
    await _settle(const Duration(milliseconds: 300));
  }
}

Future<void> _folderMenu(String folder, String item) async {
  await _tap(find.byTooltip('$folder options'));
  await _tapInPlace(find.text(item).last);
}

Future<void> _routineMenu(String routine, String item) async {
  await _tap(find.descendant(of: _routineCard(routine), matching: find.byTooltip('More')));
  await _tapInPlace(find.text(item).last);
}

String? _folderOf(String name) => _routines.routines.firstWhere((r) => r.name == name).folder;

Future<void> _openDrawer() async {
  final avatar = find.byTooltip('Settings');
  if (avatar.evaluate().isEmpty) {
    await _tab('Home');
    await _t.scrollUntilVisible(
      avatar,
      -300,
      scrollable:
          find.descendant(of: find.byType(HomeScreen), matching: find.byType(Scrollable)).first,
    );
  }
  await _tap(avatar);
  await _waitFor(find.byType(SettingsScreen));
}

Future<void> _pass(String mode) async {
  debugPrint('P7B MODE $mode');
  await _settings.setThemeMode(mode == 'dark' ? ThemeMode.dark : ThemeMode.light);
  await _settle(const Duration(seconds: 1));
  const winter = 'Winter';
  const renamed = 'Winter block';

  await _step('$mode: the Routines tab with the demo folder', () async {
    await _tab('Routines');
    await _toTop();
    await _waitFor(find.text('$_upper · 2'));
    expect(find.text('${RoutineSection.mineTitle} · 1'), findsOneWidget);
    // UX round 2: the header's folder icon went into the page's Create.
    expect(find.byTooltip('New folder'), findsNothing);
    await _shot('${mode}_01_routines_folders');
  });

  await _step('$mode: Create › Folder refuses a name in another case, then makes an empty one',
      () async {
    final create = find.byType(FloatingActionButton).evaluate().isNotEmpty
        ? find.byType(FloatingActionButton)
        : find.byTooltip('Create a routine, program or folder');
    await _tapInPlace(create);
    await _tapInPlace(find.descendant(of: find.byWidgetPredicate((w) => w is ChooserSheet), matching: find.text('Folder')));
    await _waitFor(find.textContaining('Group routines the way you train: a block, a split, a gym.'));
    final field = find.widgetWithText(TextField, 'Folder name');
    await _t.enterText(field, _upper.toUpperCase());
    await _settle();
    expect(find.text('You already have a folder called "$_upper".'), findsOneWidget);
    await _shot('${mode}_02_new_folder_refused');
    await _t.enterText(field, '  $winter ');
    await _settle();
    expect(find.text('In $_upper'), findsNWidgets(2));
    expect(find.text('In ${RoutineSection.mineTitle}'), findsOneWidget);
    FocusManager.instance.primaryFocus?.unfocus();
    await _settle();
    await _shot('${mode}_03_new_folder_named');
    await _tap(find.text('Make folder'));
    await _waitFor(find.text('Made the folder "$winter".'));
    await _waitFor(find.text('$winter · 0'));
    final tile = find.bySemanticsLabel('Add a routine to $winter');
    await _t.ensureVisible(tile);
    await _settle();
    expect(find.text('Add a routine'), findsOneWidget);
    await _shot('${mode}_04_empty_folder_tile');
  });

  await _step('$mode: the dashed tile opens Add a routine; Leg Day moves in', () async {
    await _tapInPlace(find.bySemanticsLabel('Add a routine to $winter'));
    await _waitFor(find.text('Add to $winter'));
    expect(find.descendant(of: find.byType(BottomSheet), matching: find.text(kCreateRoutineLabel)), findsOneWidget);
    expect(find.text('Or move routines here'), findsOneWidget);
    await _tapInPlace(find.widgetWithText(CheckboxListTile, _legs));
    await _shot('${mode}_05_add_to_folder_sheet');
    await _tap(find.text('Move 1 routine'));
    await _waitFor(find.text('Moved $_legs to $winter.'));
    expect(_folderOf(_legs), winter);
    // Every routine of the lifter's is filed: My routines stays, empty.
    await _waitFor(find.text('${RoutineSection.mineTitle} · 0'));
    await _t.ensureVisible(find.bySemanticsLabel('Add a routine to ${RoutineSection.mineTitle}'));
    await _settle();
    await _shot('${mode}_06_moved_my_routines_empty');
  });

  await _step('$mode: a folder\'s ⋯ and Reorder folders', () async {
    await _toTop();
    await _tap(find.byTooltip('$_upper options'));
    for (final item in ['Share', 'Reorder folders', 'Rename', 'Add a routine', 'Delete folder']) {
      expect(find.text(item), findsWidgets, reason: item);
    }
    await _shot('${mode}_07_folder_menu');
    await _tapInPlace(find.text('Reorder folders').last);
    await _waitFor(find.text('Sort A–Z'));
    expect(find.bySemanticsLabel(RegExp('Drag to move $_upper')), findsWidgets);
    await _shot('${mode}_08_reorder_folders');
    await _tap(find.text('Done'));
    await _waitGone(find.text('Sort A–Z'));
  });

  await _step('$mode: Rename keeps the routines', () async {
    await _folderMenu(winter, 'Rename');
    await _waitFor(find.text('Rename folder'));
    await _t.enterText(find.byType(TextField).last, renamed);
    FocusManager.instance.primaryFocus?.unfocus();
    await _settle();
    await _shot('${mode}_09_rename_folder');
    await _tap(find.text('Save'));
    await _waitFor(find.text('$renamed · 1'));
    expect(_folderOf(_legs), renamed);
  });

  await _step('$mode: Share a folder', () async {
    await _toTop();
    await _folderMenu(_upper, 'Share');
    await _waitFor(find.text('Share $_upper'));
    expect(find.text('Share as a message'), findsOneWidget);
    expect(find.text('As files'), findsOneWidget);
    await _shot('${mode}_10_folder_share');
    await _back();
    await _waitGone(find.text('Share $_upper'));
  });

  await _step('$mode: a routine\'s ⋯ › Move to folder', () async {
    await _routineMenu(_legs, 'Move to folder');
    await _waitFor(find.text('Move $_legs'));
    expect(find.text('Now in $renamed.'), findsOneWidget);
    expect(find.text(RoutineSection.mineTitle), findsWidgets);
    expect(find.text(_upper), findsWidgets);
    await _shot('${mode}_11_move_to_folder');
    await _back();
    await _waitGone(find.text('Move $_legs'));
  });

  await _step('$mode: long-press drag Leg Day onto the collapsed Upper body', () async {
    await _toTop();
    // Collapsed, Upper body's header sits just above Winter block's card.
    // Tapped where it is: `ensureVisible` would scroll it to the list's top
    // edge (UX round 2 put the routines first, so the list scrolls that
    // far), and a drag onto it there would scroll the list under the finger.
    await _tapInPlace(find.text('$_upper · 2'));
    await _waitGone(_routineCard('Push Day'));
    final from = _t.getCenter(find.descendant(of: _routineCard(_legs), matching: find.text(_legs)));
    final to = _t.getCenter(find.text('$_upper · 2'));
    final gesture = await _t.startGesture(from);
    await _pumpFor(kLongPressTimeout + const Duration(milliseconds: 250));
    for (var i = 1; i <= 20; i++) {
      await gesture.moveTo(Offset.lerp(from, to, i / 20)!);
      await _t.pump(const Duration(milliseconds: 32));
    }
    await _pumpFor(const Duration(milliseconds: 500));
    expect(find.text('Let go to move it here'), findsOneWidget);
    expect(find.text('Move to $_upper'), findsOneWidget);
    await _shot('${mode}_12_drag_over_folder');
    await gesture.up();
    await _settle(const Duration(seconds: 1));
    await _waitFor(find.text('Moved $_legs to $_upper.'));
    expect(_folderOf(_legs), _upper);
    await _waitFor(find.text('$_upper · 3'));
    await _shot('${mode}_13_dropped_in_folder');
    // Open again, then Leg Day back to My routines.
    await _tap(find.text('$_upper · 3'));
    await _waitFor(_routineCard('Push Day'));
    await _routineMenu(_legs, 'Move to folder');
    await _tapInPlace(find.text(RoutineSection.mineTitle).last);
    await _waitFor(find.text('Moved $_legs to ${RoutineSection.mineTitle}.'));
    expect(_folderOf(_legs), isNull);
  });

  await _step('$mode: Delete folder goes at once with Undo (UX round 1), then the empty folder is gone', () async {
    await _folderMenu(renamed, 'Delete folder');
    await _waitFor(find.text('Deleted "$renamed".'));
    expect(find.text('Undo'), findsOneWidget);
    await _shot('${mode}_14_delete_folder_undo');
    // The snackbar times out; the folder stays gone.
    await _waitGone(find.textContaining(renamed));
    expect(_sections.keptFolders, isNot(contains(renamed)));
  });

  if (_shots) {
    await _step('$mode: a .wtroutine opened from Files opens Add a shared routine', () async {
      final library = _shell.read<LibraryStore>().byId;
      final push = _routines.routines.firstWhere((r) => r.name == 'Push Day');
      final shared = SharedRoutine.of(push, _routines.itemsFor(push.id), library, folder: 'Summer');
      final name = 'Push_from_Sam_$mode${SharedRoutine.extension}';
      await _openFromAnotherApp(name, shared.encodeFile());
      // (The sheet is told by its folder switch.)
      await _waitFor(find.text('Put it in Summer'), timeout: const Duration(seconds: 30));
      expect(find.text('Add a shared routine'), findsWidgets);
      expect(find.text('Push Day'), findsWidgets);
      await _shot('${mode}_15_opened_routine');
      // A preview: nothing is added until Add.
      final count = _routines.routines.length;
      await _back();
      await _waitGone(find.text('Put it in Summer'));
      expect(_routines.routines.length, count);
    });

    await _step('$mode: a .wtbackup opened during a workout waits until it is minimised',
        () async {
      final backup = await _shell.read<BackupService>().createBackup();
      final bytes = await backup.file.readAsBytes();
      await _tab('Routines');
      await _toTop();
      await _tap(find.descendant(of: _routineCard('Push Day'), matching: find.text('Start workout')));
      await _waitFor(find.byType(ActiveSessionScreen));
      await _settle(const Duration(seconds: 1));
      // A set logged first (Minimise keeps an empty workout too, UX round 2).
      await _t.tap(find.byType(LogSetButton));
      await _settle(const Duration(milliseconds: 900));
      await _openFromAnotherApp('old_phone_$mode.wtbackup', bytes);
      await _waitFor(find.text('The backup opens once you finish or minimise this workout.'),
          timeout: const Duration(seconds: 30));
      expect(find.byType(BackupScreen), findsNothing);
      await _shot('${mode}_16_backup_waits_for_workout');
      await _tapInPlace(find.byTooltip('Minimise workout'));
      await _waitGone(find.byType(ActiveSessionScreen));
      await _waitFor(find.text('Restore this backup?'), timeout: const Duration(seconds: 30));
      await _shot('${mode}_17_opened_backup_checked');
      // Nothing restored: back to the tabs.
      while (find.byType(BackupScreen).evaluate().isNotEmpty) {
        await _back();
      }
      // The workout discarded.
      await _tab('Home');
      await _waitFor(find.byKey(WorkoutInProgressBar.barKey));
      await _tap(find.byKey(WorkoutInProgressBar.barKey));
      await _waitFor(find.byType(ActiveSessionScreen));
      final list = find
          .descendant(of: find.byType(ActiveSessionScreen), matching: find.byType(Scrollable))
          .first;
      await _t.scrollUntilVisible(find.text('Discard workout'), 300, scrollable: list);
      await _tap(find.text('Discard workout'));
      // The bar's question, then its Undo (F191): deleted once that runs out.
      await _waitFor(find.textContaining(RegExp(r'^Discard .+\?$')));
      await _tap(find.text('Discard workout').last);
      await _waitGone(find.byType(ActiveSessionScreen));
      await _waitGone(find.textContaining('Discarded '));
    });
  }

  await _step('$mode: a file that is neither, and one that couldn\'t be read', () async {
    final tmp = await getTemporaryDirectory();
    final dir = Directory('${tmp.path}/opened_files/p7b_$mode')..createSync(recursive: true);
    final photo = File('${dir.path}/photo.jpg')
      ..writeAsBytesSync(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0, 0x10]));
    await _platformSends({'name': 'photo.jpg', 'path': photo.path});
    await _waitFor(find.text('${AppInfo.name} opens shared routines (.wtroutine) and backups '
        '(.wtbackup). photo.jpg is neither.'));
    expect(photo.existsSync(), isFalse, reason: 'its copy discarded unread');
    await _shot('${mode}_18_other_file');
    await _platformSends({'name': 'Legs.wtroutine', 'error': 'unreadable'});
    await _waitFor(find.text('Couldn\'t open Legs.wtroutine. Save it to Files, then try again.'));
    await _shot('${mode}_19_unreadable_file');
    ScaffoldMessenger.of(_shell).hideCurrentSnackBar();
    await _settle();
  });

  await _step('$mode: the drawer\'s Send feedback', () async {
    final opened = <Uri>[];
    var opens = false;
    final url = Uri.parse('https://forms.gle/p7b-feedback');
    AppInfo.debugFeedbackUrl = url;
    final real = HelpLinks.openUrl;
    HelpLinks.openUrl = (u) async {
      opened.add(u);
      return opens;
    };
    try {
      await _openDrawer();
      await _waitFor(find.text('Send feedback'));
      expect(find.text('What works, what doesn\'t, what\'s missing'), findsOneWidget);
      await _shot('${mode}_20_drawer_send_feedback');
      await _tapInPlace(find.text('Send feedback'));
      await _waitFor(
          find.text('Couldn\'t open the feedback form. Check your connection and try again.'));
      expect(opened, [url]);
      await _shot('${mode}_21_feedback_failed');
      ScaffoldMessenger.of(_shell).hideCurrentSnackBar();
      opens = true;
      await _openDrawer();
      await _tapInPlace(find.text('Send feedback'));
      expect(opened, [url, url]);
      expect(find.textContaining('Couldn\'t open the feedback form'), findsNothing);
    } finally {
      HelpLinks.openUrl = real;
      AppInfo.debugFeedbackUrl = null;
    }
  });

  await _step('$mode: Welcome\'s Restore from a backup', () async {
    final nav = Navigator.of(_shell, rootNavigator: true);
    nav.push(MaterialPageRoute<void>(builder: (_) => const WelcomeScreen()));
    await _settle(const Duration(seconds: 1));
    await _waitFor(find.text(kRestorePrompt));
    expect(find.text(kImportPrompt), findsOneWidget);
    final view = MediaQuery.of(_t.element(find.byType(WelcomeScreen)));
    debugPrint('P7B note: Welcome on ${view.size} (padding ${view.padding}): '
        'import at ${_t.getRect(find.text(kImportPrompt))}, '
        'restore at ${_t.getRect(find.text(kRestorePrompt))}');
    await _shot('${mode}_22_welcome_restore');
    await _t.ensureVisible(find.text(kRestorePrompt));
    await _settle();
    await _shot('${mode}_22b_welcome_restore_scrolled');
    await _tap(find.text(kRestorePrompt));
    await _waitFor(find.byType(BackupScreen));
    expect(find.text('Choose a backup file'), findsWidgets);
    await _shot('${mode}_23_backup_from_welcome');
    await _back();
    await _waitGone(find.byType(BackupScreen));
    await _back();
    await _waitGone(find.byType(WelcomeScreen));
  });

  await _step('$mode: the experienced plan page: Import and Restore', () async {
    final nav = Navigator.of(_shell, rootNavigator: true);
    nav.pushNamed(AppRoutes.onboardingPlan, arguments: {
      'answers': {'level': 'advanced'},
    });
    await _settle(const Duration(seconds: 1));
    await _waitFor(find.byType(PlanPreviewPage));
    final page = find.byType(PlanPreviewPage);
    final import = find.descendant(of: page, matching: find.text(kImportLabel));
    await _t.ensureVisible(import);
    await _settle();
    expect(find.descendant(of: page, matching: find.text(kRestorePrompt)), findsOneWidget);
    expect(find.descendant(of: page, matching: find.text('Change answers')), findsOneWidget);
    await _shot('${mode}_24_plan_experienced');
    await _tap(import);
    await _waitFor(find.byType(WorkoutImportScreen));
    await _shot('${mode}_25_import_from_plan');
    await _back();
    await _waitGone(find.byType(WorkoutImportScreen));
    await _back();
    await _waitGone(find.byType(PlanPreviewPage));
  });

  await _step('$mode: the Beginner\'s plan page: Restore', () async {
    final nav = Navigator.of(_shell, rootNavigator: true);
    nav.pushNamed(AppRoutes.onboardingPlan, arguments: {
      'answers': {'level': 'beginner', 'days': 3, 'equipment': 'gym'},
    });
    await _settle(const Duration(seconds: 1));
    await _waitFor(find.byType(PlanPreviewPage));
    final page = find.byType(PlanPreviewPage);
    final restore = find.descendant(of: page, matching: find.text(kRestorePrompt));
    await _t.scrollUntilVisible(restore, 300,
        scrollable: find.descendant(of: page, matching: find.byType(Scrollable)).first);
    await _settle();
    expect(find.descendant(of: page, matching: find.text(kImportLabel)), findsNothing);
    await _shot('${mode}_26_plan_beginner_restore');
    await _back();
    await _waitGone(find.byType(PlanPreviewPage));
  });
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('P7 rest part 2: folders, opened files, entry points, dark and light',
      (tester) async {
    _t = tester;
    // The empty sections' tiles are found by their labels.
    final semantics = tester.ensureSemantics();
    final prefs = await SharedPreferences.getInstance();
    await InstallMarker.resetIfNewInstall(prefs, await InstallMarker.directory());
    final keys = [
      RestStore.permissionAskedKey,
      RestStore.exactAskedKey,
      SettingsController.themeModeKey,
    ];
    final before = {for (final k in keys) k: prefs.get(k)};
    // No permission card in the workout this starts.
    await prefs.setBool(RestStore.permissionAskedKey, true);
    await prefs.setBool(RestStore.exactAskedKey, true);
    _acks = Directory('${(await getApplicationDocumentsDirectory()).path}/p7b_shots')
      ..createSync(recursive: true);
    await app.main();
    await _waitFor(find.byType(MainShell));
    _settings = _shell.read<SettingsController>();
    _routines = _shell.read<RoutineStore>();
    _sections = _shell.read<RoutineSectionsStore>();
    await _settle();
    try {
      for (final mode in ['dark', 'light']) {
        await _pass(mode);
      }
    } finally {
      for (final MapEntry(:key, :value) in before.entries) {
        switch (value) {
          case null:
            await prefs.remove(key);
          case final bool b:
            await prefs.setBool(key, b);
          case final String s:
            await prefs.setString(key, s);
          case final int i:
            await prefs.setInt(key, i);
        }
      }
      debugPrint('P7B MODE done');
      semantics.dispose();
    }
  });
}
