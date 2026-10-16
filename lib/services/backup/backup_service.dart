import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../../db/schema.dart';
import '../export/csv_export_service.dart' show BackgroundRunner;
import '../export/workout_csv.dart';
import 'backup_archive.dart';
import 'backup_format.dart';
import 'backup_section.dart';
import 'database_section.dart';
import 'preferences_section.dart';

/// A backup written to disk.
class BackupFile {
  const BackupFile({required this.file, required this.counts, required this.createdAt});

  final File file;
  final DateTime createdAt;

  /// What it holds, section by section.
  final Map<String, List<BackupCount>> counts;

  int count(String key) => [
        for (final c in counts.values.expand((c) => c))
          if (c.key == key) c.value,
      ].fold(0, (a, b) => a + b);
}

/// One section of a backup next to what this phone has now.
class SectionPreview {
  const SectionPreview({required this.section, required this.backup, required this.current});

  final BackupSection section;
  final List<BackupCount> backup;
  final List<BackupCount> current;
}

/// A backup file read and checked, with what restoring it would change:
/// the dry run shown before anything is replaced.
class BackupPreview {
  BackupPreview._({
    required this.fileName,
    required this.createdAt,
    required this.schemaVersion,
    required this.sections,
    required this.skipped,
    required this.kept,
    required List<PreparedSection> prepared,
  }) : _prepared = prepared;

  final String? fileName;

  /// When the backup was made.
  final DateTime createdAt;
  final int schemaVersion;

  /// The sections that will be restored, in restore order.
  final List<SectionPreview> sections;

  /// Sections in the file that this app doesn't know (a newer build's):
  /// left out.
  final List<String> skipped;

  /// This app's sections that the backup doesn't have: the phone keeps its
  /// own (English labels, shown through `tr`). Those whose counts the
  /// preview doesn't list are left out.
  final List<String> kept;

  final List<PreparedSection> _prepared;

  int _value(List<BackupCount> counts, String key) =>
      counts.where((c) => c.key == key).fold(0, (n, c) => n + c.value);

  /// What the backup holds under [key] (`workouts`), across sections.
  int backupCount(String key) => sections.fold(0, (n, s) => n + _value(s.backup, key));

  /// What this phone holds under [key] now.
  int currentCount(String key) => sections.fold(0, (n, s) => n + _value(s.current, key));

  /// What a restore takes off this phone under [key] (`workouts`) that the
  /// backup doesn't bring back ([PreparedSection.removes]).
  int replaceRemoves(String key) => _prepared.fold(0, (n, s) => n + _value(s.removes, key));

  /// Restoring replaces a workout that is still open on this phone.
  bool get replacesWorkoutInProgress => currentCount('in_progress') > 0;

  /// This phone holds nothing of the lifter's ([BackupService.holdsData]):
  /// Replace and Merge end the same, and there is nothing to warn about.
  bool get phoneIsEmpty => !sections.any((s) => BackupService.holdsData(s.current));
}

/// Restored, but some later step failed. The database (and every section
/// not named) is the backup's; [safetyCopy] holds what was here before.
class RestoreIncompleteException implements Exception {
  const RestoreIncompleteException(this.failedSteps, {required this.safetyCopy});

  final List<String> failedSteps;
  final File safetyCopy;

  @override
  String toString() => 'RestoreIncompleteException(${failedSteps.join(', ')})';
}

/// The safety copy couldn't be written, so nothing was restored.
class SafetyCopyFailedException implements Exception {
  const SafetyCopyFailedException(this.cause);
  final Object cause;

  @override
  String toString() => 'SafetyCopyFailedException($cause)';
}

/// One extra piece of a restore, run before or after the sections.
typedef RestoreStep = Future<void> Function();

/// Runs a whole restore or merge ([restore]) inside something else: sync
/// pauses around it (`SyncController.pausedWhile`).
typedef RestoreGuard = Future<void> Function(Future<void> Function() restore);

/// What a merge did: the safety copy of the phone before it, and what the
/// backup added.
class MergeResult {
  const MergeResult({required this.safetyCopy, required this.added});

  final File safetyCopy;

  /// What was added, section by section (`workouts`, `routines`...).
  final List<BackupCount> added;

  /// What was added under [key] (`workouts`), across sections.
  int count(String key) => added.where((c) => c.key == key).fold(0, (n, c) => n + c.value);
}

/// "Back up to a file" and "Restore from a backup" (Settings › Data,
/// logging.md §12): the `.wtbackup` file ([BackupFormat]) built from a
/// registry of [BackupSection]s.
///
/// - **Back up:** every section writes its entries; the zip is built off
///   the UI thread, into the temporary folder, for the share sheet.
/// - **Restore:** [inspect] reads and checks the whole file and returns a
///   [BackupPreview] (the dry run) without changing anything. [restore]
///   then saves a safety copy of this phone's data (`documents/backups/`,
///   the newest [safetyCopiesKept]), restores the database in one
///   transaction, then every other section.
///
/// Device-local state never travels: the policies in [BackupTables] and
/// [PreferencePolicy] leave out what describes this phone rather than the
/// lifter's data. Sync's install id lives outside the database and
/// preferences (its no-backup folder), so no backup can carry it; its v7
/// bookkeeping tables must be listed as excluded in [BackupTables]. Sync
/// registers one [addStep] after the sections (`AppStorage.register`'s
/// `sync`): `adoptLocalDataset`, which queues every restored record and
/// reads the whole account again. None is needed before: the database is
/// restored in one transaction, and the engine's own calls wait for a
/// running sync, so the adopt always comes after it.
///
/// Other storage plugs in with [addSection] in `AppStorage.register`: P2's
/// `favorites` and `progress_photos` boxes as [JsonBackupSection]s and the
/// progress photo folder as a [DirectoryBackupSection], restored before
/// the records that point at it.
class BackupService {
  BackupService({
    required SharedPreferences prefs,
    required List<BackupSection> sections,
    Future<Directory> Function()? shareDirectory,
    Future<Directory> Function()? safetyDirectory,
    BackgroundRunner? runInBackground,
  })  : _prefs = prefs,
        _sections = [...sections],
        _shareDirectory = shareDirectory ?? _defaultShareDirectory,
        _safetyDirectory = safetyDirectory ?? _defaultSafetyDirectory,
        _run = runInBackground ?? Isolate.run {
    assert(_sections.isNotEmpty && _sections.first is DatabaseBackupSection,
        'the database section comes first: the others restore after it');
  }

  /// The app's backup: the database, the settings and the machine photos.
  factory BackupService.standard({
    required Database db,
    required SharedPreferences prefs,
    required Future<Directory> Function() machinePhotos,
    Future<Directory> Function()? shareDirectory,
    Future<Directory> Function()? safetyDirectory,
    BackgroundRunner? runInBackground,
  }) =>
      BackupService(
        prefs: prefs,
        sections: [
          DatabaseBackupSection(db),
          PreferencesBackupSection(prefs),
          DirectoryBackupSection(
            id: 'machine_photos',
            label: 'Machine photos',
            countLabel: 'Machine photos',
            directory: machinePhotos,
          ),
        ],
        shareDirectory: shareDirectory,
        safetyDirectory: safetyDirectory,
        runInBackground: runInBackground,
      );

  final SharedPreferences _prefs;
  final List<BackupSection> _sections;
  final Future<Directory> Function() _shareDirectory;
  final Future<Directory> Function() _safetyDirectory;
  final BackgroundRunner _run;

  final _before = <(String, RestoreStep)>[];
  final _after = <(String, RestoreStep)>[];
  final _guards = <RestoreGuard>[];

  /// The folder name, in the temporary and the documents folders.
  static const folder = 'backups';

  /// How many safety copies are kept; the oldest go first.
  static const safetyCopiesKept = 3;

  /// The folder, inside the safety copies', that weekly copies go to.
  static const weeklyFolder = 'weekly';

  /// How many weekly copies are kept (logging.md §12.4), and how many
  /// calendar days apart they are made.
  static const weeklyCopiesKept = 4;
  static const weeklyEveryDays = 7;

  /// The Home nudge (logging.md §12.4): shown once there are
  /// [nudgeMinWorkouts] workouts and no backup file for [nudgeAfter], and
  /// after a dismissal not again for [nudgeAfter].
  static const nudgeMinWorkouts = 10;
  static const nudgeAfter = Duration(days: 30);

  /// When the lifter last dismissed the nudge (epoch ms). This phone's own,
  /// like [lastBackupKey].
  static const nudgeDismissedKey = 'data.backupNudgeDismissedAt';

  /// When this phone last made a backup file (epoch ms). This phone's own
  /// bookkeeping: `data.*` never travels in a backup.
  static const lastBackupKey = 'data.lastBackupAt';

  /// When a backup file from elsewhere (picked, or opened from another app)
  /// last became everything this phone has (epoch ms): its workouts are in
  /// that file, though this phone made none ([lastBackupKey] stays as it
  /// was, so "Last backup" names only this phone's). Device-local too.
  static const coveredKey = 'data.fileCoveredAt';

  static Future<Directory> _defaultShareDirectory() async =>
      Directory(p.join((await getTemporaryDirectory()).path, folder));

  static Future<Directory> _defaultSafetyDirectory() async =>
      Directory(p.join((await getApplicationDocumentsDirectory()).path, folder));

  /// The folder safety copies are kept in, e.g. to keep it out of iCloud.
  Future<Directory> safetyDirectory() => _safetyDirectory();

  List<BackupSection> get sections => List.unmodifiable(_sections);

  /// Adds a section, restored after the ones before it. Its [BackupSection.id]
  /// must be new.
  void addSection(BackupSection section) {
    if (_sections.any((s) => s.id == section.id)) {
      throw ArgumentError.value(section.id, 'section', 'already registered');
    }
    _sections.add(section);
  }

  /// Adds [step], named [name] for error reports: [beforeRestore] ones run
  /// before anything is replaced (a failure stops the restore), the others
  /// after every section.
  void addStep(String name, RestoreStep step, {bool beforeRestore = false}) =>
      (beforeRestore ? _before : _after).add((name, step));

  /// Runs every later [restore] and [merge] inside [guard] (the first
  /// added is the outermost), steps included: sync stops for the whole
  /// restore.
  void addGuard(RestoreGuard guard) => _guards.add(guard);

  /// When this phone last made a backup file; null before the first.
  late final ValueNotifier<DateTime?> lastBackupAt = ValueNotifier(_storedLastBackup());

  DateTime? _storedLastBackup() {
    final ms = _prefs.get(lastBackupKey);
    return ms is int ? DateTime.fromMillisecondsSinceEpoch(ms) : null;
  }

  /// When a restore last left this phone holding just a backup file's
  /// data ([coveredKey]); null if never.
  late final ValueNotifier<DateTime?> fileCoveredAt = ValueNotifier(() {
    final ms = _prefs.get(coveredKey);
    return ms is int ? DateTime.fromMillisecondsSinceEpoch(ms) : null;
  }());

  /// When the lifter last closed the Home nudge; null if never.
  late final ValueNotifier<DateTime?> nudgeDismissedAt = ValueNotifier(() {
    final ms = _prefs.get(nudgeDismissedKey);
    return ms is int ? DateTime.fromMillisecondsSinceEpoch(ms) : null;
  }());

  /// Whether Home should suggest a backup now: [workouts] finished
  /// workouts, at least [nudgeMinWorkouts], none of them in a backup for
  /// [nudgeAfter], and the nudge not closed in that time. A backup is a
  /// file this phone made, one it was just restored from ([fileCoveredAt]),
  /// or the account's last sync ([cloudBackedUpAt], null while Back up &
  /// sync is off or stuck): those aren't phone-only copies. A weekly copy
  /// doesn't count: it stays on this phone.
  bool shouldNudge({required int workouts, DateTime? cloudBackedUpAt, DateTime? now}) {
    final at = now ?? clock.now();
    bool old(DateTime? t) => t == null || at.difference(t) >= nudgeAfter;
    final backedUp = [lastBackupAt.value, fileCoveredAt.value, cloudBackedUpAt]
        .whereType<DateTime>()
        .fold<DateTime?>(null, (a, b) => a == null || b.isAfter(a) ? b : a);
    return workouts >= nudgeMinWorkouts && old(backedUp) && old(nudgeDismissedAt.value);
  }

  /// Whether [counts] (a section's [BackupSection.currentCounts]) hold
  /// anything of the lifter's: a figure the restore preview lists, or a
  /// workout in progress. Settings and Routines tab state don't count: a
  /// fresh phone writes some at once.
  static bool holdsData(List<BackupCount> counts) =>
      counts.any((c) => (c.shown || c.key == 'in_progress') && c.value > 0);

  /// Whether this phone has anything a backup would carry ([holdsData]):
  /// without it, Back up has nothing to save.
  Future<bool> phoneHasData() async {
    for (final s in _sections) {
      if (holdsData(await s.currentCounts())) return true;
    }
    return false;
  }

  /// Closes the nudge for [nudgeAfter].
  Future<void> dismissNudge() async {
    final now = clock.now();
    nudgeDismissedAt.value = now;
    await _prefs.setInt(nudgeDismissedKey, now.millisecondsSinceEpoch);
  }

  /// Records that this phone now holds just what a backup file from
  /// elsewhere has ([coveredKey]): a Replace, or a merge onto a phone with
  /// no workouts. Not for a safety or weekly copy, which stay here.
  Future<void> markCoveredByFile() async {
    final now = clock.now();
    fileCoveredAt.value = now;
    await _prefs.setInt(coveredKey, now.millisecondsSinceEpoch);
  }

  /// Records that [backup] left the phone: the lifter picked a target in
  /// the share sheet (or the platform can't tell). A dismissed sheet is no
  /// backup.
  Future<void> markBackedUp(BackupFile backup) async {
    lastBackupAt.value = backup.createdAt;
    await _prefs.setInt(lastBackupKey, backup.createdAt.millisecondsSinceEpoch);
  }

  // ---- back up -------------------------------------------------------------

  /// Writes a backup of everything to the share folder, replacing the
  /// last one there.
  Future<BackupFile> createBackup() async {
    final dir = await _shareDirectory();
    await _clear(dir);
    final now = clock.now();
    return _writeTo(File(p.join(dir.path, BackupFormat.fileName(now))), now);
  }

  Future<BackupFile> _writeTo(File file, DateTime now) async {
    final out = BackupWriter();
    final counts = <String, List<BackupCount>>{};
    for (final s in _sections) {
      counts[s.id] = await s.export(out);
    }
    final manifest = <String, Object?>{
      'format': BackupFormat.id,
      'version': BackupFormat.version,
      'schema_version': Schema.version,
      'created_at': WorkoutCsv.isoLocal(now),
      'created_at_ms': now.millisecondsSinceEpoch,
      'sections': {
        for (final s in _sections)
          s.id: {
            'version': s.version,
            'counts': {for (final c in counts[s.id]!) c.key: c.value},
          },
      },
    };
    await _writeInBackground(_run, file.path, manifest, out.entries, now);
    return BackupFile(file: file, counts: counts, createdAt: now);
  }

  /// Static, so the closure sent to the isolate holds only plain values.
  static Future<void> _writeInBackground(BackgroundRunner run, String path,
          Map<String, Object?> manifest, List<BackupEntry> entries, DateTime modified) =>
      run(() => BackupArchive.write(path, manifest, entries, modified: modified));

  static Future<BackupContents> _readInBackground(BackgroundRunner run, Uint8List bytes) =>
      run(() => BackupArchive.read(bytes));

  // ---- restore -------------------------------------------------------------

  /// Reads and checks [bytes] as a backup, and every section in it, without
  /// changing anything: the dry run. Throws a [BackupException] the lifter
  /// can read when the file can't be restored.
  Future<BackupPreview> inspect(Uint8List bytes, {String? fileName}) async {
    final contents = await _readInBackground(_run, bytes);
    final reader = BackupReader(contents);
    final manifest = contents.manifest;
    final schema = manifest['schema_version'];
    if (schema is! int || schema < BackupFormat.minSchemaVersion) {
      throw BackupDamagedException('schema version $schema');
    }
    if (schema > Schema.version) {
      throw BackupTooNewException('schema $schema > ${Schema.version}');
    }
    final createdMs = manifest['created_at_ms'];
    if (createdMs is! int) throw const BackupDamagedException('no date');
    final listed = manifest['sections'];
    if (listed is! Map<String, Object?>) throw const BackupDamagedException('no sections');

    final previews = <SectionPreview>[];
    final prepared = <PreparedSection>[];
    final kept = <String>[];
    for (final s in _sections) {
      final info = listed[s.id];
      if (info == null) {
        if (s.isRequired) throw BackupDamagedException('no ${s.id} section');
        // Named only when the preview would list what it holds: an older
        // backup needn't say the phone keeps its Routines tab state.
        if ((await s.currentCounts()).any((c) => c.shown)) kept.add(s.label);
        continue;
      }
      final version = info is Map<String, Object?> ? info['version'] : null;
      if (version is! int || version < 1) throw BackupDamagedException('${s.id} version');
      if (version > s.version) {
        throw BackupTooNewException('${s.id} version $version > ${s.version}');
      }
      final ready = await s.prepare(reader, version: version);
      prepared.add(ready);
      final current = await s.currentCounts();
      previews.add(SectionPreview(section: s, backup: ready.counts, current: current));
    }
    final known = {for (final s in _sections) s.id};
    return BackupPreview._(
      fileName: fileName,
      createdAt: DateTime.fromMillisecondsSinceEpoch(createdMs),
      schemaVersion: schema,
      sections: previews,
      skipped: [for (final id in listed.keys) if (!known.contains(id)) id],
      kept: kept,
      prepared: prepared,
    );
  }

  /// Replaces this phone's data with [preview]'s backup, and returns the
  /// safety copy of what was here.
  ///
  /// Order: the [addStep]s that run first, then the safety copy (if it
  /// can't be written, nothing is restored: [SafetyCopyFailedException]),
  /// then the database section in one transaction (a failure rolls it back
  /// and is rethrown; nothing else has changed), then the other sections
  /// and the later steps. A failure among those is reported, with the rest
  /// still run, as a [RestoreIncompleteException].
  Future<File> restore(BackupPreview preview) async =>
      (await _replaceOrMerge(preview, (ready) async {
        await ready.apply();
        return const [];
      }))
          .safetyCopy;

  /// Adds what [preview]'s backup has and this phone doesn't, keeping
  /// everything here as it is (logging.md §12.3's Merge): workouts,
  /// routines, exercises and goals by id, settings the phone has never
  /// set, photos it lacks. The same order, safety copy and errors as
  /// [restore].
  Future<MergeResult> merge(BackupPreview preview) =>
      _replaceOrMerge(preview, (ready) => ready.merge());

  Future<MergeResult> _replaceOrMerge(
      BackupPreview preview, Future<List<BackupCount>> Function(PreparedSection ready) apply) async {
    late MergeResult result;
    Future<void> run() async => result = await _replaceOrMergeNow(preview, apply);
    var guarded = run;
    for (final guard in _guards.reversed) {
      final inner = guarded;
      guarded = () => guard(inner);
    }
    await guarded();
    return result;
  }

  Future<MergeResult> _replaceOrMergeNow(
      BackupPreview preview, Future<List<BackupCount>> Function(PreparedSection ready) apply) async {
    for (final (_, step) in _before) {
      await step();
    }
    final File safety;
    try {
      safety = await _writeSafetyCopy();
    } catch (e) {
      throw SafetyCopyFailedException(e);
    }

    final failed = <String>[];
    final added = <BackupCount>[];
    for (final (i, ready) in preview._prepared.indexed) {
      final section = preview.sections[i].section;
      if (section.isRequired) {
        added.addAll(await apply(ready));
        continue;
      }
      try {
        added.addAll(await apply(ready));
      } catch (e) {
        debugPrint('Restore: ${section.id} failed: $e');
        failed.add(section.label);
      }
    }
    for (final (name, step) in _after) {
      try {
        await step();
      } catch (e) {
        debugPrint('Restore: $name failed: $e');
        failed.add(name);
      }
    }
    if (failed.isNotEmpty) throw RestoreIncompleteException(failed, safetyCopy: safety);
    return MergeResult(safetyCopy: safety, added: added);
  }

  Future<File> _writeSafetyCopy() async {
    final dir = await _safetyDirectory();
    await dir.create(recursive: true);
    final now = clock.now();
    final backup = await _writeTo(File(p.join(dir.path, BackupFormat.safetyFileName(now))), now);
    final copies = await safetyCopies();
    for (final old in copies.skip(safetyCopiesKept)) {
      await old.delete();
    }
    return backup.file;
  }

  /// The safety copies on this phone, newest first.
  Future<List<File>> safetyCopies() async => _copiesIn(await _safetyDirectory());

  Future<Directory> _weeklyDirectory() async =>
      Directory(p.join((await _safetyDirectory()).path, weeklyFolder));

  /// The weekly copies on this phone, newest first.
  Future<List<File>> weeklyCopies() async => _copiesIn(await _weeklyDirectory());

  static Future<List<File>> _copiesIn(Directory dir) async {
    if (!await dir.exists()) return const [];
    final files = [
      await for (final f in dir.list())
        if (f is File && p.extension(f.path) == BackupFormat.extension) f,
    ];
    // The names sort by time.
    return files..sort((a, b) => p.basename(b.path).compareTo(p.basename(a.path)));
  }

  /// Writes a copy of everything to the weekly folder (`documents/backups/
  /// weekly/`) when the newest one there is [weeklyEveryDays] days old or
  /// there is none, and keeps the newest [weeklyCopiesKept] (logging.md
  /// §12.4). It
  /// guards against a damaged database, not a lost phone, so it doesn't
  /// count as a backup ([lastBackupAt]). Skipped while the phone has
  /// nothing of the lifter's. Returns the copy made, or null.
  Future<File?> writeWeeklyCopyIfDue() async {
    final now = clock.now();
    final copies = await weeklyCopies();
    if (copies.isNotEmpty) {
      final n = BackupFormat.timeOf(p.basename(copies.first.path)) ??
          await copies.first.lastModified();
      // Calendar days, so a clock change doesn't skip a week.
      final due = DateTime(n.year, n.month, n.day + weeklyEveryDays, n.hour, n.minute, n.second);
      if (now.isBefore(due)) return null;
    }
    final counts = await _sections.first.currentCounts();
    if (!counts.any((c) => c.value > 0)) return null;
    final dir = await _weeklyDirectory();
    await dir.create(recursive: true);
    final backup = await _writeTo(File(p.join(dir.path, BackupFormat.weeklyFileName(now))), now);
    for (final old in (await weeklyCopies()).skip(weeklyCopiesKept)) {
      await old.delete();
    }
    return backup.file;
  }

  /// Deletes the shared backup, every safety copy and the weekly copies
  /// ("Erase all data", which also clears [lastBackupKey]).
  Future<void> clear() async {
    lastBackupAt.value = null;
    fileCoveredAt.value = null;
    nudgeDismissedAt.value = null;
    await _clear(await _shareDirectory());
    await _clear(await _safetyDirectory());
  }

  static Future<void> _clear(Directory dir) async {
    if (await dir.exists()) await dir.delete(recursive: true);
  }
}
