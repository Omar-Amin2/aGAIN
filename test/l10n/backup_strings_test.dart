// The backup's words that reach the screen through tr(value), not a
// tr('literal') the catalog test can see: the sections' and counts' labels
// (the restore preview's rows, "keeps its own", "Almost restored") and the
// erase and restore steps' names. Each has its Arabic, and so does every
// reason a file is refused (F135: the preview and its errors showed in
// English to an Arabic lifter).
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/l10n/ar_catalog.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/services/app_storage.dart';
import 'package:workout_tracker/services/backup/backup_format.dart';

import '../support/harness.dart';

void main() {
  tearDown(L10n.reset);

  testWidgets('every section, count and step name has its Arabic', (tester) async {
    final app = await pumpApp(tester);
    final counts = (await tester.runAsync(() async => [
          for (final s in app.backup.sections) ...await s.currentCounts(),
        ]))!;
    final shown = <String>[
      for (final s in app.backup.sections) s.label,
      for (final c in counts) c.label,
      ...app.eraser.stepNames,
      AppStorage.syncRestoreStep,
    ];
    expect([for (final s in shown) if (!arCatalog.containsKey(s)) s], isEmpty);
  });

  test('every reason a backup is refused reads in Arabic', () {
    const refused = <BackupException>[
      NotABackupException('not a zip'),
      BackupDamagedException('no manifest'),
      BackupTooNewException('schema 99'),
      BackupRestoreFailedException('duplicate id', table: 'set_entries', rowId: '3f2a'),
    ];
    final english = [for (final e in refused) e.message];
    L10n.apply(AppLanguage.arabic);
    for (final (i, e) in refused.indexed) {
      expect(e.message, isNot(english[i]), reason: e.runtimeType.toString());
      expect(e.message, isNot(contains('set_entries')), reason: 'no table names for the lifter');
    }
  });
}
