import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

import 'backup_format.dart';

/// One entry of a backup being written. Plain data, so the list can be
/// handed to a background isolate.
class BackupEntry {
  /// [json] (maps, lists, strings, numbers, bools, null) as UTF-8 JSON,
  /// compressed.
  const BackupEntry.json(this.name, Object this.json)
      : bytes = null,
        path = null,
        compress = true;

  const BackupEntry.bytes(this.name, Uint8List this.bytes, {this.compress = true})
      : json = null,
        path = null;

  /// The file at [path], read when the zip is written. Stored as it is by
  /// default: photos are compressed already.
  const BackupEntry.file(this.name, String this.path, {this.compress = false})
      : json = null,
        bytes = null;

  final String name;
  final Object? json;
  final Uint8List? bytes;
  final String? path;
  final bool compress;

  Uint8List _read() {
    if (bytes != null) return bytes!;
    if (path != null) return File(path!).readAsBytesSync();
    return Uint8List.fromList(utf8.encode(jsonEncode(json)));
  }
}

/// A backup read back and checked: the manifest, and every entry it lists
/// (`.json` entries decoded).
class BackupContents {
  const BackupContents({required this.manifest, required this.json, required this.files});

  final Map<String, Object?> manifest;

  /// Decoded `.json` entries, by name.
  final Map<String, Object?> json;

  /// Every other entry's bytes, by name.
  final Map<String, Uint8List> files;

  /// Entry names under [prefix] (`files/machine_photos/`), A–Z.
  List<String> filesUnder(String prefix) =>
      [for (final n in files.keys) if (n.startsWith(prefix)) n]..sort();
}

/// Reads and writes the `.wtbackup` zip ([BackupFormat]). Both run
/// synchronously, so the app calls them in a background isolate.
class BackupArchive {
  BackupArchive._();

  /// Writes [entries] to a zip at [path], then `manifest.json`: [manifest]
  /// with each entry's SHA-256 and size under `files`. The zip is written
  /// next to [path] and renamed over it once complete, so a crash never
  /// leaves half a backup under the real name. Entries are read one at a
  /// time, so photos don't all sit in memory at once.
  static void write(String path, Map<String, Object?> manifest, List<BackupEntry> entries,
      {DateTime? modified}) {
    final names = <String>{};
    for (final e in entries) {
      if (!BackupFormat.isSafeEntryName(e.name) ||
          e.name == BackupFormat.manifestName ||
          e.name == BackupFormat.markerName) {
        throw ArgumentError.value(e.name, 'name', 'not a valid backup entry name');
      }
      if (!names.add(e.name)) throw ArgumentError.value(e.name, 'name', 'used twice');
    }
    final partial = File('$path.partial');
    partial.parent.createSync(recursive: true);
    final out = OutputFileStream(partial.path);
    try {
      final zip = ZipEncoder()
        ..startEncode(out, level: DeflateLevel.defaultCompression, modified: modified);
      zip.add(ArchiveFile.bytes(BackupFormat.markerName, utf8.encode(BackupFormat.id))
        ..compression = CompressionType.none);
      final files = <String, Object?>{};
      for (final e in entries) {
        final data = e._read();
        files[e.name] = {'sha256': sha256.convert(data).toString(), 'size': data.length};
        zip.add(ArchiveFile.bytes(e.name, data)
          ..compression = e.compress ? CompressionType.deflate : CompressionType.none);
      }
      final withFiles = {...manifest, 'files': files};
      final manifestJson = const JsonEncoder.withIndent(' ').convert(withFiles);
      zip.add(ArchiveFile.bytes(BackupFormat.manifestName, utf8.encode(manifestJson)));
      zip.endEncode();
      out.closeSync();
    } catch (_) {
      if (out.isOpen) out.closeSync();
      if (partial.existsSync()) partial.deleteSync();
      rethrow;
    }
    partial.renameSync(path);
  }

  /// Unpacks a backup and checks it: a zip with our manifest, a container
  /// version this app reads, and every listed entry present with the
  /// manifest's size and SHA-256. Entries the manifest doesn't list are
  /// ignored. Throws [NotABackupException], [BackupTooNewException] or
  /// [BackupDamagedException].
  static BackupContents read(Uint8List bytes) {
    // Every zip starts with a local file header ("PK\x03\x04"), or with the
    // end record when it is empty.
    if (bytes.length < 22 || bytes[0] != 0x50 || bytes[1] != 0x4B) {
      throw const NotABackupException('not a zip');
    }
    final Archive zip;
    try {
      zip = ZipDecoder().decodeBytes(bytes);
    } catch (e) {
      throw BackupDamagedException('unreadable zip: $e');
    }
    final manifestFile = zip.find(BackupFormat.manifestName);
    if (manifestFile == null || !manifestFile.isFile) {
      // Ours cut short (the zip's index and the manifest come last), or
      // another zip.
      throw startsWithMarker(bytes)
          ? const BackupDamagedException('no manifest')
          : const NotABackupException('no manifest');
    }
    final manifest = _decodeJson(_bytesOf(manifestFile, BackupFormat.manifestName),
        BackupFormat.manifestName, (detail) => BackupDamagedException('manifest: $detail'));
    if (manifest is! Map<String, Object?> || manifest['format'] != BackupFormat.id) {
      throw const NotABackupException('another format');
    }
    final version = manifest['version'];
    if (version is! int || version < 1) throw BackupDamagedException('container version $version');
    if (version > BackupFormat.version) {
      throw BackupTooNewException('container version $version > ${BackupFormat.version}');
    }

    final listed = manifest['files'];
    if (listed is! Map<String, Object?>) throw const BackupDamagedException('no file list');
    var total = 0;
    final expected = <String, ({String sha, int size})>{};
    for (final MapEntry(key: name, value: info) in listed.entries) {
      if (!BackupFormat.isSafeEntryName(name)) throw BackupDamagedException('unsafe name $name');
      if (info is! Map<String, Object?> || info['sha256'] is! String || info['size'] is! int) {
        throw BackupDamagedException('no checksum for $name');
      }
      final size = info['size'] as int;
      total += size;
      if (size < 0 || total > BackupFormat.maxTotalBytes) {
        throw BackupDamagedException('too large ($total bytes)');
      }
      expected[name] = (sha: info['sha256'] as String, size: size);
    }

    final json = <String, Object?>{};
    final files = <String, Uint8List>{};
    for (final MapEntry(key: name, value: want) in expected.entries) {
      final entry = zip.find(name);
      if (entry == null || !entry.isFile) throw BackupDamagedException('missing $name');
      if (entry.size != want.size) throw BackupDamagedException('$name: size ${entry.size}');
      final data = _bytesOf(entry, name);
      if (data.length != want.size || sha256.convert(data).toString() != want.sha) {
        throw BackupDamagedException('$name: checksum');
      }
      if (name.endsWith('.json')) {
        json[name] = _decodeJson(data, name, BackupDamagedException.new);
      } else {
        files[name] = data;
      }
    }
    return BackupContents(manifest: manifest, json: json, files: files);
  }

  /// Whether the zip's first entry is our stored [BackupFormat.markerName]:
  /// read from its local header, which survives when the end of the file
  /// (the index) doesn't. Also how a file another app opened in this one
  /// is told for a backup when its name doesn't say (`OpenedFileKind`).
  static bool startsWithMarker(Uint8List bytes) {
    const header = 30;
    if (bytes.length < header || bytes[2] != 0x03 || bytes[3] != 0x04) return false;
    int u16(int at) => bytes[at] | bytes[at + 1] << 8;
    final nameLength = u16(26);
    final dataAt = header + nameLength + u16(28);
    final marker = utf8.encode(BackupFormat.markerName);
    final id = utf8.encode(BackupFormat.id);
    if (u16(8) != 0 || nameLength != marker.length || bytes.length < dataAt + id.length) {
      return false;
    }
    for (var i = 0; i < marker.length; i++) {
      if (bytes[header + i] != marker[i]) return false;
    }
    for (var i = 0; i < id.length; i++) {
      if (bytes[dataAt + i] != id[i]) return false;
    }
    return true;
  }

  static Uint8List _bytesOf(ArchiveFile entry, String name) {
    try {
      return entry.readBytes() ?? Uint8List(0);
    } catch (e) {
      throw BackupDamagedException('$name: $e');
    }
  }

  static Object? _decodeJson(
      Uint8List data, String name, BackupException Function(String detail) error) {
    try {
      return jsonDecode(utf8.decode(data));
    } on FormatException catch (e) {
      throw error('$name: ${e.message}');
    }
  }
}
