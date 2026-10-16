import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'backup_archive.dart';
import 'backup_format.dart';

/// One figure of a section's summary: "Workouts: 120".
class BackupCount {
  const BackupCount(this.key, this.label, this.value, {this.shown = true});

  /// Stable, for the manifest (`workouts`).
  final String key;

  /// For the lifter (`Workouts`): the English, which the screen shows
  /// through `tr` so it follows a language changed since launch.
  final String label;
  final int value;

  /// Whether the restore preview lists it. Counts that mean nothing to a
  /// lifter (the number of preference keys, Routines tab state, an open
  /// workout, which has its own warning) are kept for the code and the
  /// manifest but not shown.
  final bool shown;

  @override
  String toString() => '$label: $value';
}

/// What a section adds to a backup being written.
class BackupWriter {
  final entries = <BackupEntry>[];

  void addJson(String name, Object json) => entries.add(BackupEntry.json(name, json));

  void addFile(String name, File file, {bool compress = false}) =>
      entries.add(BackupEntry.file(name, file.path, compress: compress));

  void addBytes(String name, Uint8List bytes, {bool compress = true}) =>
      entries.add(BackupEntry.bytes(name, bytes, compress: compress));
}

/// A checked backup, as each section reads it.
class BackupReader {
  const BackupReader(this.contents);

  final BackupContents contents;

  Map<String, Object?> get manifest => contents.manifest;

  /// The database schema the backup was made at.
  int get schemaVersion => manifest['schema_version'] as int;

  Object? json(String name) => contents.json[name];

  bool has(String name) => contents.json.containsKey(name) || contents.files.containsKey(name);

  Uint8List? file(String name) => contents.files[name];

  List<String> filesUnder(String prefix) => contents.filesUnder(prefix);
}

/// One part of the phone's data in a backup: the database, the settings,
/// a folder of photos, and P2's Hive boxes (`AppStorage.register`).
///
/// A section writes its own entries under names it owns, reads them back,
/// and replaces this phone's copy on restore. Sections are kept in a
/// registry (`BackupService.addSection`), so storage added later plugs in
/// without changing the format: a backup without a section leaves that
/// part of the phone as it is, and a section this app doesn't know is
/// skipped and named in the summary.
abstract class BackupSection {
  /// The section's key in the manifest. Never rename it.
  String get id;

  /// For the summary ("Machine photos").
  String get label;

  /// This section's own format version. A backup with a newer one is
  /// refused, like a newer schema.
  int get version;

  /// A backup without this section is refused (the database).
  bool get isRequired => false;

  /// Adds the section's entries to [out]; returns what it wrote.
  Future<List<BackupCount>> export(BackupWriter out);

  /// What this phone holds now, in the same terms as [export].
  Future<List<BackupCount>> currentCounts();

  /// Reads and checks the section in [backup], written at [version], and
  /// gets it ready to restore. Changes nothing on the phone; throws a
  /// [BackupException] if the section can't be restored.
  Future<PreparedSection> prepare(BackupReader backup, {required int version});
}

/// A section read and checked, ready to replace the phone's copy or to be
/// merged into it.
abstract class PreparedSection {
  /// One made of [counts] and the callbacks. Without [merge], merging
  /// leaves this phone's copy as it is and adds nothing.
  factory PreparedSection(List<BackupCount> counts, Future<void> Function() apply,
      {Future<List<BackupCount>> Function()? merge, List<BackupCount> removes}) = _Prepared;

  /// What the backup holds.
  List<BackupCount> get counts;

  /// What this phone has that [apply] takes away and the backup doesn't
  /// bring back (workouts logged since it was made), in the same terms as
  /// [counts]: the preview warns before a Replace. Empty when the section
  /// doesn't say.
  List<BackupCount> get removes;

  /// Replaces this phone's data with the backup's.
  Future<void> apply();

  /// Adds what the backup has and this phone doesn't, leaving everything
  /// the phone has as it is (logging.md §12.3's Merge). Returns what it
  /// added.
  Future<List<BackupCount>> merge();
}

/// A [PreparedSection] made of callbacks.
class _Prepared implements PreparedSection {
  _Prepared(this.counts, this._apply,
      {Future<List<BackupCount>> Function()? merge, this.removes = const []})
      : _merge = merge;

  @override
  final List<BackupCount> counts;
  @override
  final List<BackupCount> removes;
  final Future<void> Function() _apply;
  final Future<List<BackupCount>> Function()? _merge;

  @override
  Future<void> apply() => _apply();

  @override
  Future<List<BackupCount>> merge() => _merge?.call() ?? Future.value(const []);
}

/// A section that is one JSON value: the shape for a small key-value store
/// such as a Hive box. P2's boxes register this way in
/// `AppStorage.register`, for example:
///
/// ```dart
/// JsonBackupSection(
///   id: 'favorites', label: 'Favourite exercises', countLabel: 'Favourites',
///   read: () async => favorites.toJson(),
///   validate: FavoritesStore.parse,
///   write: (json) => favorites.replaceAll(FavoritesStore.parse(json)),
///   merge: (json) => favorites.addMissing(FavoritesStore.parse(json)),
///   count: (json) => FavoritesStore.parse(json).length,
/// )
/// ```
///
/// [validate] throws a [FormatException] for a value it can't write; it
/// runs before anything on the phone changes. [merge] adds the backup's
/// value to the phone's (for favourites, the union) and returns how many
/// it added; without it, a merge keeps the phone's value.
class JsonBackupSection implements BackupSection {
  JsonBackupSection({
    required this.id,
    required this.label,
    required this.countLabel,
    required Future<Object?> Function() read,
    required Future<void> Function(Object? json) write,
    required int Function(Object? json) count,
    void Function(Object? json)? validate,
    Future<int> Function(Object? json)? merge,
    this.version = 1,
    this.showCount = true,
  })  : _read = read,
        _write = write,
        _count = count,
        _validate = validate,
        _merge = merge;

  @override
  final String id;
  @override
  final String label;
  @override
  final int version;

  /// What [count] counts ("Favourites").
  final String countLabel;

  /// Whether the restore preview lists the count ([BackupCount.shown]).
  final bool showCount;
  final Future<Object?> Function() _read;
  final Future<void> Function(Object? json) _write;
  final int Function(Object? json) _count;
  final void Function(Object? json)? _validate;
  final Future<int> Function(Object? json)? _merge;

  @override
  bool get isRequired => false;

  String get _entry => '$id.json';

  @override
  Future<List<BackupCount>> export(BackupWriter out) async {
    final value = await _read();
    out.addJson(_entry, {'value': value});
    return [BackupCount(id, countLabel, _count(value), shown: showCount)];
  }

  @override
  Future<List<BackupCount>> currentCounts() async =>
      [BackupCount(id, countLabel, _count(await _read()), shown: showCount)];

  @override
  Future<PreparedSection> prepare(BackupReader backup, {required int version}) async {
    final json = backup.json(_entry);
    if (json is! Map<String, Object?> || !json.containsKey('value')) {
      throw BackupDamagedException('$id: no value');
    }
    final value = json['value'];
    try {
      _validate?.call(value);
      final merge = _merge;
      return PreparedSection(
        [BackupCount(id, countLabel, _count(value), shown: showCount)],
        () => _write(value),
        merge: merge == null
            ? null
            : () async => [BackupCount(id, countLabel, await merge(value), shown: showCount)],
      );
    } on Object catch (e) {
      throw BackupDamagedException('$id: $e');
    }
  }
}

/// A folder of files the lifter made (machine photos; P2's progress
/// photo images), stored under `files/<id>/` with their paths relative
/// to the folder. Restoring replaces the whole folder: the backup's files
/// are unpacked next to it first, then swapped in, so a failure part way
/// leaves the old folder as it was. Merging adds the backup's files the
/// folder lacks and never overwrites one.
class DirectoryBackupSection implements BackupSection {
  DirectoryBackupSection({
    required this.id,
    required this.label,
    required this.countLabel,
    required Future<Directory> Function() directory,
    bool Function()? writable,
    this.version = 1,
    this.showCount = true,
  })  : _directory = directory,
        _writable = writable;

  @override
  final String id;
  @override
  final String label;
  @override
  final int version;

  /// What a file is called in the summary ("Photos").
  final String countLabel;

  /// Whether the restore preview lists the count ([BackupCount.shown]).
  final bool showCount;
  final Future<Directory> Function() _directory;

  /// False while the folder's files can't be kept with what lists them
  /// (P2's progress photos while their box is the in-memory stand-in): a
  /// restore or merge of this section then fails before it touches the
  /// folder, so the phone's files stay with their records. Backing up
  /// still reads the folder.
  final bool Function()? _writable;

  @override
  bool get isRequired => false;

  String get _prefix => 'files/$id/';

  void _checkWritable() {
    if (!(_writable?.call() ?? true)) throw StateError('$id can\'t be restored this launch');
  }

  /// Regular files under [dir], with their `/`-separated relative paths
  /// (links and anything odd left out), A–Z.
  static Future<List<(String, File)>> _files(Directory dir) async {
    if (!await dir.exists()) return const [];
    final found = <(String, File)>[];
    await for (final f in dir.list(recursive: true, followLinks: false)) {
      if (f is! File) continue;
      final relative = p.split(p.relative(f.path, from: dir.path)).join('/');
      if (BackupFormat.isSafeEntryName(relative)) found.add((relative, f));
    }
    return found..sort((a, b) => a.$1.compareTo(b.$1));
  }

  @override
  Future<List<BackupCount>> export(BackupWriter out) async {
    final files = await _files(await _directory());
    for (final (relative, file) in files) {
      out.addFile('$_prefix$relative', file);
    }
    // An empty folder still writes an entry, so a restore knows the section
    // was there and empties the phone's folder.
    out.addJson('$id.json', {'files': [for (final (relative, _) in files) relative]});
    return [BackupCount(id, countLabel, files.length, shown: showCount)];
  }

  @override
  Future<List<BackupCount>> currentCounts() async =>
      [BackupCount(id, countLabel, (await _files(await _directory())).length,
          shown: showCount)];

  @override
  Future<PreparedSection> prepare(BackupReader backup, {required int version}) async {
    final index = backup.json('$id.json');
    final listed = index is Map<String, Object?> ? index['files'] : null;
    if (listed is! List || listed.any((f) => f is! String)) {
      throw BackupDamagedException('$id: no file list');
    }
    final names = List<String>.from(listed);
    for (final name in names) {
      if (!BackupFormat.isSafeEntryName(name) || backup.file('$_prefix$name') == null) {
        throw BackupDamagedException('$id: missing $name');
      }
    }
    File target(Directory dir, String name) {
      final file = File(p.joinAll([dir.path, ...name.split('/')]));
      // isSafeEntryName already rules this out; checked again where it
      // matters.
      if (!p.isWithin(dir.path, file.path)) {
        throw BackupDamagedException('$id: $name is outside the folder');
      }
      return file;
    }

    Future<List<BackupCount>> merge() async {
      _checkWritable();
      final dir = await _directory();
      var added = 0;
      for (final name in names) {
        final file = target(dir, name);
        if (await file.exists()) continue;
        await file.parent.create(recursive: true);
        // Written aside, then moved in: a file is never half there.
        final part = File('${file.path}.restoring');
        await part.writeAsBytes(backup.file('$_prefix$name')!, flush: true);
        await part.rename(file.path);
        added++;
      }
      return [BackupCount(id, countLabel, added, shown: showCount)];
    }

    return PreparedSection([BackupCount(id, countLabel, names.length, shown: showCount)],
        merge: merge, () async {
      _checkWritable();
      final dir = await _directory();
      final staging = Directory('${dir.path}.restoring');
      if (await staging.exists()) await staging.delete(recursive: true);
      await staging.create(recursive: true);
      for (final name in names) {
        final file = target(staging, name);
        await file.parent.create(recursive: true);
        await file.writeAsBytes(backup.file('$_prefix$name')!, flush: true);
      }
      if (await dir.exists()) await dir.delete(recursive: true);
      await staging.rename(dir.path);
    });
  }
}
