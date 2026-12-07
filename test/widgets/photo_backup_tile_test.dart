// Progress-photo backup's switch (Pro, audit C1) as the photos screen and
// Back up & sync show it: off by default with its one line, asked before it
// turns on, "· Pro" once Pro is on sale, and a photo that is in the account
// but not on this phone yet shown as "In your backup", not as missing. In
// Arabic too, right to left. The phone is SyncPhone's (FakeSyncRemote) with
// FakePhotoStorage: no network.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/progress_photo.dart';
import 'package:workout_tracker/screens/account_screen.dart';
import 'package:workout_tracker/screens/settings/backup_data_settings_page.dart';
import 'package:workout_tracker/services/backup/backup_service.dart';
import 'package:workout_tracker/services/cloud/fake_photo_storage.dart';
import 'package:workout_tracker/services/cloud/photo_backup.dart';
import 'package:workout_tracker/state/account_controller.dart';
import 'package:workout_tracker/state/history_store.dart';
import 'package:workout_tracker/state/photo_backup_controller.dart';
import 'package:workout_tracker/state/pro_controller.dart';
import 'package:workout_tracker/state/progress_photo_store.dart';
import 'package:workout_tracker/state/routine_store.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/widgets/photo_backup_tile.dart';
import 'package:workout_tracker/widgets/progress_photo_image.dart';

import '../support/arabic_audit.dart';
import '../support/harness.dart' show openTestProgressPhotos, pumpApp;
import '../support/sync_phone.dart';

class _Pro extends ChangeNotifier {
  bool usable = true;
}

void main() {
  setUpAll(() async => L10n.init());
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(L10n.reset);

  /// Closes what [pump] opened; each test calls it before it ends (a sync
  /// controller left running keeps its timers).
  late Future<void> Function() close;

  /// A signed-in phone with photo backup, and the tile (and a photo's image)
  /// in an app.
  Future<(SyncPhone, PhotoBackupController, ProgressPhotoStore)> pump(
    WidgetTester tester, {
    bool arabic = false,
    _Pro? pro,
    ProgressPhoto? Function(ProgressPhotoStore store)? image,
  }) async {
    final phone = await SyncPhone.open('A', remote: testRemote());
    final dir = Directory.systemTemp.createTempSync('wt_photo_tile');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = await openTestProgressPhotos(dir);
    final backup = PhotoBackupController(
      backup: PhotoBackup(store: store, remote: phone.remote, files: FakePhotoStorage(), ledger: PhotoBackupLedger.memory()),
      account: phone.account,
      sync: phone.sync,
      proUsable: () => (pro ?? _Pro()).usable,
    )..start();
    await phone.signIn(tester);
    await SyncPhone.settle(tester);
    if (arabic) L10n.apply(AppLanguage.arabic);
    final shown = image?.call(store);
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: store),
        ChangeNotifierProvider<PhotoBackupController?>.value(value: backup),
      ],
      child: MaterialApp(
        theme: buildAppTheme(AppPalettes.competition),
        locale: L10n.locale,
        supportedLocales: L10n.supportedLocales,
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(
          body: ListView(children: [
            const PhotoBackupTile(),
            const PhotoBackupTile.panel(),
            if (shown != null) SizedBox(height: 120, child: ProgressPhotoImage(photo: shown)),
          ]),
        ),
      ),
    ));
    await tester.pump();
    close = () async {
      await tester.pumpWidget(const SizedBox());
      backup.dispose();
      await phone.close();
    };
    return (phone, backup, store);
  }

  testWidgets('off by default, said in one line, in both places', (tester) async {
    final (_, backup, _) = await pump(tester);
    expect(find.text('Back up progress photos'), findsNWidgets(2));
    expect(find.text('Off. Body photos stay on this phone unless you turn this on.'), findsNWidgets(2));
    final switches = tester.widgetList<SwitchListTile>(find.byType(SwitchListTile));
    expect(switches.every((s) => !s.value), isTrue);
    expect(backup.on, isFalse);
    await close();
  });

  testWidgets('turning it on asks first, naming what goes where; Cancel leaves it off', (tester) async {
    final (_, backup, _) = await pump(tester);
    await tester.tap(find.byType(SwitchListTile).first);
    await tester.pumpAndSettle();
    expect(find.text('Back up progress photos?'), findsOneWidget);
    expect(find.textContaining('Google Firebase in the EU'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(backup.on, isFalse);

    await tester.tap(find.byType(SwitchListTile).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Back up photos'));
    await drive(tester, Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(backup.on, isTrue);
    expect(find.text('Photo backup is on. Photos upload in the background.'), findsOneWidget);
    expect(find.text('On. Kept in your account in the EU; only you can see them.'), findsNWidgets(2));

    // Off asks too: the copies in the account go.
    await tester.tap(find.byType(SwitchListTile).last);
    await tester.pumpAndSettle();
    expect(find.text('Stop backing up photos?'), findsOneWidget);
    await tester.tap(find.text('Turn off and delete'));
    await drive(tester, Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(backup.on, isFalse);
    await close();
  });

  testWidgets('once Pro is on sale, a free lifter sees "· Pro" on it', (tester) async {
    await pump(tester, pro: _Pro()..usable = false);
    expect(find.text('Back up progress photos · Pro'), findsNWidgets(2));
    await close();
  });

  testWidgets('a photo in the account, not on this phone yet, shows "In your backup", not missing', (tester) async {
    late ProgressPhoto photo;
    final (phone, backup, store) = await pump(tester, image: (store) {
      photo = ProgressPhoto(id: 'p1', imagePath: p.join(ProgressPhotoStore.folder, 'p1.jpg'), takenAt: DateTime(2026, 10, 1));
      return photo;
    });
    await store.putFromCloud(photo);
    await backup.ledger.put(phone.account.user!.uid, 'p1', const LedgerEntry(fingerprint: 'x', updatedAt: 1));
    await tester.pumpAndSettle();
    expect(backup.downloads(photo), isTrue);
    expect(find.text('In your backup'), findsOneWidget);
    expect(find.text('File missing'), findsNothing);
    await close();
  });

  testWidgets('in Arabic, right to left, with no English left', (tester) async {
    await pump(tester, arabic: true);
    expect(L10n.isArabic, isTrue);
    expect(find.text(tr('Back up progress photos')), findsNWidgets(2));
    expect(tr('Back up progress photos'), isNot('Back up progress photos'));
    expect(Directionality.of(tester.element(find.byType(SwitchListTile).first)), TextDirection.rtl);
    expect(englishOnScreen(tester), isEmpty);
    // The status lines, each in Arabic.
    for (final line in [
      'Off. Needs Back up & sync. Body photos stay on this phone unless you turn this on.',
      'New photos stay on this phone without Pro. Your account keeps {0}.',
      'On. Downloading {0} from your account.',
      'On. {0} waiting for the network.',
      'On. {0} waiting to upload.',
      'On. {0} can\'t be backed up: 10 MB or more, or not a photo.',
      'Your progress photos are copied to your account, kept by Google Firebase in the EU, where only you can see them. New photos follow. Turning this off deletes the copies.',
      'The copies in your account are deleted, for every phone you sign in on. The photos on your phones stay.',
      'In your backup',
      ', downloading from your backup',
    ]) {
      expect(tr(line), isNot(line), reason: line);
    }
    await close();
  });

  testWidgets('tapping when Back up & sync is off opens Backup & data', (tester) async {
    final app = await pumpApp(tester);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AccountController?>.value(value: app.account),
          ChangeNotifierProvider<AccountController>.value(value: app.account),
          Provider<BackupService>.value(value: app.backup),
          ChangeNotifierProvider<HistoryStore>.value(value: app.history),
          ChangeNotifierProvider<RoutineStore>.value(value: app.routines),
          ChangeNotifierProvider<ProController>.value(value: app.pro),
          ChangeNotifierProvider<PhotoBackupController?>.value(value: app.photoSharing.backup),
        ],
        child: MaterialApp(
          theme: buildAppTheme(AppPalettes.competition),
          home: const Scaffold(body: PhotoBackupTile()),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(PhotoBackupTile), findsOneWidget);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(find.byType(BackupDataSettingsPage), findsOneWidget);
    expect(find.byType(AccountScreen), findsNothing);
  });
}
