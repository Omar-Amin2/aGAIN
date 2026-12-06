import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/welcome_screen.dart';
import 'package:workout_tracker/services/legacy_auth_migration.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/state/training_profile.dart';

import '../db/fixtures/schema_v3.dart';
import '../support/harness.dart';
import '../support/navigation.dart';

const _name = SettingsController.displayNameKey;
const _session = LegacyAuthMigration.sessionKey;

/// A `users` row as the local sign-up wrote it.
Map<String, Object?> _user(String id, String name, {int createdAt = 1000}) => {
      'id': id,
      'email': '$id@example.test',
      'display_name': name,
      'password_hash': 'hash',
      'salt': 'salt',
      'created_at': createdAt,
    };

Future<void> _insertUsers(Database db, List<Map<String, Object?>> users) async {
  for (final u in users) {
    await db.insert('users', u);
  }
}

/// A routine and a finished workout: an install that has been used.
Future<void> _insertData(Database db) async {
  await db.insert('routines', {'id': 'r', 'name': 'Legs', 'created_at': 5000});
  await db.insert('workout_sessions',
      {'id': 's', 'date': 10000, 'duration_seconds': 60, 'routine_id': 'r', 'finished_at': 70000});
}

void main() {
  sqfliteFfiInit();

  group('on the database', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('wt_legacy_auth'));
    tearDown(() => dir.delete(recursive: true));

    /// A v3 database file (the last build with local accounts) holding
    /// [users], and data unless [withData] is false, opened and so upgraded
    /// through the app's helper with [prefs], as the app opens it: v7 drops
    /// `users` and keeps the accounts' names there.
    Future<Database> v3Install(List<Map<String, Object?>> users,
        {bool withData = true, required SharedPreferences prefs}) async {
      final path = p.join(dir.path, 'v3.db');
      final old = await databaseFactoryFfi.openDatabase(path,
          options: OpenDatabaseOptions(
            version: 3,
            onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
            onCreate: (db, _) async {
              for (final s in schemaV3) {
                await db.execute(s);
              }
              await _insertUsers(db, users);
              if (withData) await _insertData(db);
            },
          ));
      await old.close();
      final h = await DatabaseHelper.open(factory: databaseFactoryFfi, path: path, prefs: prefs);
      addTearDown(h.close);
      return h.db;
    }

    Future<SharedPreferences> prefs(Map<String, Object> values) async {
      SharedPreferences.setMockInitialValues(values);
      return SharedPreferences.getInstance();
    }

    test('signed in with data: the name stays, the session goes, and Welcome is skipped '
        'with the same rest', () async {
      final p = await prefs({_session: 'u', TrainingProfile.legacyRestKey: 120});
      final db = await v3Install([_user('u', 'Sam Lifter')], prefs: p);

      await LegacyAuthMigration.run(db, p);

      expect(p.getString(_name), 'Sam Lifter');
      expect(p.containsKey(_session), isFalse);
      final training = TrainingProfile(p);
      expect(training.isOnboarded, isTrue);
      expect(training.level, ExperienceLevel.intermediate);
      expect((training.restCompoundSeconds, training.restOtherSeconds), (120, 120));
      expect(p.containsKey(TrainingProfile.legacyRestKey), isFalse);
      expect(await db.rawQuery("SELECT name FROM sqlite_master WHERE name = 'users'"), isEmpty,
          reason: 'v7 dropped the old accounts');
      expect(p.containsKey(DatabaseHelper.legacyAccountsKey), isFalse, reason: 'read once, then removed');
    });

    test('the upgrade keeps only each account\'s id and name, never an email or a hash', () async {
      final p = await prefs({});
      await v3Install([_user('a', 'Ana'), _user('b', 'Ben', createdAt: 2000)], prefs: p);
      expect(jsonDecode(p.getString(DatabaseHelper.legacyAccountsKey)!), [
        {'id': 'a', 'name': 'Ana'},
        {'id': 'b', 'name': 'Ben'},
      ]);
    });

    test('every key the local accounts kept goes, and nothing else', () async {
      final p = await prefs({
        _session: 'u',
        'auth.rememberEmail': 'sam@example.test',
        'account.uid': 'cloud-uid',
        'settings.unit': 'kg',
      });
      final db = await v3Install([_user('u', 'Sam')], prefs: p);
      await LegacyAuthMigration.run(db, p);
      expect(p.getKeys().where((k) => k.startsWith('auth.')), isEmpty);
      expect((p.getString('account.uid'), p.getString('settings.unit')), ('cloud-uid', 'kg'));
    });

    test('signed out with one account: that account\'s name is kept', () async {
      final p = await prefs({});
      final db = await v3Install([_user('u', '  Sam  ')], prefs: p);
      await LegacyAuthMigration.run(db, p);
      expect(p.getString(_name), 'Sam');
      expect(TrainingProfile(p).isOnboarded, isTrue);
    });

    test('the signed-in account is the one named, among several', () async {
      final p = await prefs({_session: 'b'});
      final db = await v3Install([_user('a', 'Ana'), _user('b', 'Ben', createdAt: 2000)], prefs: p);
      await LegacyAuthMigration.run(db, p);
      expect(p.getString(_name), 'Ben');
    });

    test('several accounts and no session: no name is guessed', () async {
      final p = await prefs({});
      final db = await v3Install([_user('a', 'Ana'), _user('b', 'Ben')], prefs: p);
      await LegacyAuthMigration.run(db, p);
      expect(p.containsKey(_name), isFalse);
      expect(TrainingProfile(p).isOnboarded, isTrue, reason: 'the data still skips Welcome');
    });

    test('an account with no data: the name stays, and Welcome comes next', () async {
      final p = await prefs({_session: 'u'});
      final db = await v3Install([_user('u', 'Sam')], withData: false, prefs: p);
      await LegacyAuthMigration.run(db, p);
      expect(p.getString(_name), 'Sam');
      expect(p.containsKey(_session), isFalse);
      expect(TrainingProfile(p).isOnboarded, isFalse);
    });

    test('a name the lifter already has, or clears later, is never replaced', () async {
      final p = await prefs({_session: 'u', _name: 'Samantha'});
      final db = await v3Install([_user('u', 'Sam')], prefs: p);
      await LegacyAuthMigration.run(db, p);
      expect(p.getString(_name), 'Samantha');

      // Cleared in Settings, then the app is opened again.
      await p.remove(_name);
      await LegacyAuthMigration.run(db, p);
      expect(p.containsKey(_name), isFalse);
    });

    test('a fresh install: only the check is recorded', () async {
      final h = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
      addTearDown(h.close);
      final p = await prefs({});
      await LegacyAuthMigration.run(h.db, p);
      expect(p.getKeys(), {'training.legacyChecked'});
      expect(TrainingProfile(p).isOnboarded, isFalse);
    });
  });

  testWidgets('a legacy install opens on the tabs as before: its name, its routine, its rest',
      (tester) async {
    final app = await pumpApp(
      tester,
      onboarded: false,
      prefs: {_session: 'u', TrainingProfile.legacyRestKey: 120},
      v3Seed: (db) async {
        await _insertUsers(db, [_user('u', 'Sam Lifter')]);
        await db.insert('routines', {'id': 'r', 'name': 'Legs', 'created_at': DateTime(2026).millisecondsSinceEpoch});
      },
    );

    expect(find.byType(WelcomeScreen), findsNothing);
    expect(find.byType(MainShell), findsOneWidget);
    expect(find.text('Hi, Sam'), findsOneWidget);
    // Its routine is kept, filed in My workouts; with no program running,
    // Home asks for one rather than feature it (owner, 4 Dec).
    expect(app.routines.routines.single.name, 'Legs');
    expect(find.text('No program running'), findsOneWidget);
    expect(app.training.level, ExperienceLevel.intermediate);

    await openSettingsGroup(tester, SettingsGroup.account);
    expect(find.text('Sam Lifter'), findsOneWidget);
    await tester.tap(find.byTooltip('Edit'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Sam Lifter'), findsOneWidget);
    await tester.tap(find.byTooltip('Back').last);
    await tester.pumpAndSettle();
    await leaveSettings(tester);
    await openSettingsGroup(tester, SettingsGroup.workout);
    await revealInSettings(tester, find.text('Rest timer & alerts'));
    await tester.tap(find.text('Rest timer & alerts'));
    await tester.pumpAndSettle();
    expect(find.text('2:00'), findsNWidgets(2), reason: 'big lifts and the rest keep 2:00');
    expect(find.text('Log out'), findsNothing);
  });

  testWidgets('an upgraded legacy install lists its routines as before: newest first; Home features none '
      'with no program running', (tester) async {
    int ms(int month) => DateTime(2026, month).millisecondsSinceEpoch;
    await pumpApp(
      tester,
      onboarded: false,
      prefs: {_session: 'u'},
      v3Seed: (db) async {
        await _insertUsers(db, [_user('u', 'Sam Lifter')]);
        for (final (id, name, month) in [('a', 'Push', 1), ('b', 'Legs', 3), ('c', 'Pull', 2)]) {
          await db.insert('routines', {'id': id, 'name': name, 'created_at': ms(month)});
        }
      },
    );
    expect(find.byType(MainShell), findsOneWidget);
    // No program running: Home asks for one, and features no routine
    // (owner, 4 Dec).
    expect(find.text('No program running'), findsOneWidget);
    for (final name in ['Legs', 'Push', 'Pull']) {
      expect(find.text(name), findsNothing, reason: name);
    }

    await tester.tap(find.text('Programs'));
    await tester.pumpAndSettle();
    double top(String name) => tester.getTopLeft(find.text(name)).dy;
    expect(top('Legs'), lessThan(top('Pull')));
    expect(top('Pull'), lessThan(top('Push')));
  });
}
