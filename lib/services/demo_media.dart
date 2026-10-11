import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Alignment;
import 'package:flutter/services.dart';

/// Where one demo file comes from: the app's own bundle, or a download kept
/// on the phone once it has come down ([DemoService]).
@immutable
sealed class DemoSource {
  const DemoSource();
}

/// A file shipped in the app: the starter programs' frames in
/// `assets/demos/`, or a demo pack's files in `assets/demo_pack/`.
final class DemoAsset extends DemoSource {
  const DemoAsset(this.name);

  /// The asset's key, e.g. `assets/demos/Barbell_Squat_0.webp`.
  final String name;

  @override
  bool operator ==(Object other) => other is DemoAsset && other.name == name;

  @override
  int get hashCode => name.hashCode;

  @override
  String toString() => 'DemoAsset($name)';
}

/// A file downloaded from [url] the first time it is needed and kept in the
/// demo folder at [cachePath] from then on, so it works offline after that.
final class DemoDownload extends DemoSource {
  const DemoDownload({required this.url, required this.cachePath});

  final String url;

  /// Relative to `DemoService.directory`: a dataset frame keeps its own path
  /// (`Barbell_Squat/0.jpg`), a pack's files go under `pack/`.
  final String cachePath;

  @override
  bool operator ==(Object other) =>
      other is DemoDownload && other.url == url && other.cachePath == cachePath;

  @override
  int get hashCode => Object.hash(url, cachePath);

  @override
  String toString() => 'DemoDownload($cachePath)';
}

/// The still picture a list thumbnail shows for a demo: a photo, or the
/// first frame of an animation ([animated]), which a list never plays.
@immutable
class DemoStill {
  const DemoStill(this.source, {this.animated = false, this.focus = Alignment.center});

  final DemoSource source;

  /// A GIF or animated WebP: only its first frame is shown.
  final bool animated;

  /// Where a square crop of it centres, on the figure.
  final Alignment focus;

  @override
  bool operator ==(Object other) =>
      other is DemoStill &&
      other.source == source &&
      other.animated == animated &&
      other.focus == focus;

  @override
  int get hashCode => Object.hash(source, animated, focus);
}

/// One exercise's demo, whatever it is made of: still frames looped (the
/// free-exercise-db start and end photos, the default), one animated image
/// (GIF, animated WebP) or a video (MP4). The player (`ExerciseDemo`)
/// plays each kind; where the files come from is a [DemoSource], so a
/// licensed pack ([DemoPack]) drops in without code changes.
@immutable
sealed class DemoMedia {
  const DemoMedia({
    required this.aspectRatio,
    this.thumbnail,
    this.focus = Alignment.center,
    this.fromPack = false,
  });

  /// The player's box, width over height.
  final double aspectRatio;

  /// A still made for lists, when the media brings one; otherwise lists use
  /// the first frame ([still]).
  final DemoSource? thumbnail;

  /// Where a square thumbnail's crop centres (on the figure).
  final Alignment focus;

  /// From the installed demo pack rather than the exercise dataset.
  final bool fromPack;

  /// Every file the player needs on the phone.
  List<DemoSource> get sources;

  /// What a list thumbnail shows: [thumbnail], else the first frame. A
  /// video has no frame a list can show without a player, so without a
  /// [thumbnail] it has none.
  DemoStill? get still;

  /// The files [DemoService.prefetch] keeps ready: [sources] and the
  /// [thumbnail].
  List<DemoSource> get files => [...sources, ?thumbnail];
}

/// Still frames shown in turn, like a GIF: the dataset's start and end
/// position photos are this.
final class DemoFrames extends DemoMedia {
  const DemoFrames(
    this.frames, {
    super.aspectRatio = datasetAspectRatio,
    super.thumbnail,
    super.focus,
    super.fromPack,
  });

  /// free-exercise-db's photos are 3:2.
  static const datasetAspectRatio = 3 / 2;

  /// One or more, in order (never empty: the manifest and
  /// `DemoService.framesOf` make none rather than an empty one).
  final List<DemoSource> frames;

  @override
  List<DemoSource> get sources => frames;

  @override
  DemoStill get still => DemoStill(thumbnail ?? frames.first, focus: focus);
}

/// One animated image (GIF, animated WebP or APNG), which Flutter decodes
/// and plays itself.
final class DemoAnimation extends DemoMedia {
  const DemoAnimation(
    this.source, {
    super.aspectRatio = 1,
    super.thumbnail,
    super.focus,
    super.fromPack,
  });

  final DemoSource source;

  @override
  List<DemoSource> get sources => [source];

  @override
  DemoStill get still => thumbnail != null
      ? DemoStill(thumbnail!, focus: focus)
      : DemoStill(source, animated: true, focus: focus);
}

/// A short looping video (MP4 / H.264), played muted.
final class DemoVideo extends DemoMedia {
  const DemoVideo(
    this.source, {
    super.aspectRatio = 1,
    super.thumbnail,
    super.focus,
    super.fromPack,
  });

  final DemoSource source;

  @override
  List<DemoSource> get sources => [source];

  @override
  DemoStill? get still => thumbnail == null ? null : DemoStill(thumbnail!, focus: focus);
}

/// A licensed exercise demo pack (animations or videos), described by
/// `assets/demo_pack/manifest.json`: which file shows each exercise. With no
/// pack (the manifest ships empty) every exercise keeps its free-exercise-db
/// photos. How to add one: `docs/plan/manual-steps.md`, "Adding a licensed
/// demo pack".
///
/// ```json
/// {
///   "format": 1,
///   "name": "Studio pack",
///   "credit": "Animations © Studio, used under licence",
///   "licence": "The licence text, for the app's licence page",
///   "baseUrl": "https://cdn.example.com/demos/",
///   "exercises": {
///     "seed-back-squat": "back_squat.gif",
///     "fedb-Barbell_Curl": {"file": "barbell_curl.mp4", "thumbnail": "barbell_curl.png",
///                           "aspectRatio": 1.0, "focus": [0, -0.2]},
///     "fedb-Crunches": {"frames": ["crunch_0.png", "crunch_1.png"]}
///   }
/// }
/// ```
///
/// Keys are the app's exercise ids (`seed-…` and `fedb-…`, as in
/// `assets/data/exercises.json`). A file is the bundled asset
/// `assets/demo_pack/<file>` when the app has it, otherwise it is downloaded
/// from `baseUrl` once and kept on the phone; an `https://` address is
/// downloaded from there. The kind follows the extension (`.gif`, `.webp`,
/// `.apng`: animation; `.mp4`, `.m4v`, `.mov`: video; `.png`, `.jpg`: a
/// still) unless `"kind"` says `frames`, `animation` or `video`.
@immutable
class DemoPack {
  const DemoPack._({
    this.name,
    this.credit,
    this.licence,
    this.entries = const {},
    this.problems = const [],
  });

  /// No pack: every exercise shows its dataset photos.
  static const empty = DemoPack._();

  /// Where a bundled pack lives. Asset folders don't include their
  /// subfolders, so the files sit next to the manifest.
  static const folder = 'assets/demo_pack/';
  static const manifestAsset = '${folder}manifest.json';

  /// The manifest format this build reads; a newer one is ignored whole.
  static const format = 1;

  /// Under `DemoService.directory`, where downloaded pack files are kept.
  static const cacheFolder = 'pack';

  final String? name;

  /// Shown under a pack's demo, as its licence usually asks.
  final String? credit;

  /// Added to the app's licence page under [name].
  final String? licence;

  /// Each exercise id's media.
  final Map<String, DemoMedia> entries;

  /// What was skipped while reading the manifest, and why (logged).
  final List<String> problems;

  bool get isEmpty => entries.isEmpty;

  DemoMedia? mediaFor(String exerciseId) => entries[exerciseId];

  static const _animationExtensions = {'gif', 'webp', 'apng'};
  static const _videoExtensions = {'mp4', 'm4v', 'mov'};
  static const _stillExtensions = {'png', 'jpg', 'jpeg'};

  /// The longest list of frames a pack entry may have.
  static const maxFrames = 8;

  /// Reads a manifest. [bundled] is every asset in the app (the
  /// `AssetManifest`), so a file the app ships plays from there. Entries that
  /// can't be used are skipped and listed in [problems]; a manifest that
  /// isn't one at all throws a [FormatException].
  factory DemoPack.parse(String source, {Set<String> bundled = const {}}) {
    final Object? json;
    try {
      json = jsonDecode(source);
    } on FormatException catch (e) {
      throw FormatException('The demo pack manifest is not JSON: ${e.message}');
    }
    if (json is! Map<String, Object?>) {
      throw const FormatException('The demo pack manifest must be a JSON object');
    }
    final Map<String, Object?> root = json;
    final problems = <String>[];
    final version = root['format'] ?? format;
    if (version is! int || version < 1) {
      throw FormatException('Unknown demo pack format: $version');
    }
    if (version > format) {
      return DemoPack._(problems: ['Format $version is newer than this app reads ($format)']);
    }
    String? text(String key) {
      final v = root[key];
      if (v == null) return null;
      if (v is! String) {
        problems.add('"$key" is not text');
        return null;
      }
      final t = v.trim();
      return t.isEmpty ? null : t;
    }

    final baseUrl = _baseUrl(text('baseUrl'), problems);
    final exercises = root['exercises'] ?? const <String, Object?>{};
    if (exercises is! Map<String, Object?>) {
      throw const FormatException('"exercises" must be an object of exercise id → media');
    }
    final entries = <String, DemoMedia>{};
    for (final MapEntry(key: id, value: spec) in exercises.entries) {
      if (id.trim().isEmpty) {
        problems.add('An entry has no exercise id');
        continue;
      }
      try {
        entries[id] = _entry(spec, baseUrl: baseUrl, bundled: bundled);
      } on FormatException catch (e) {
        problems.add('$id: ${e.message}');
      }
    }
    return DemoPack._(
      name: text('name'),
      credit: text('credit'),
      licence: text('licence'),
      entries: Map.unmodifiable(entries),
      problems: List.unmodifiable(problems),
    );
  }

  /// The pack the app ships, or [empty] when there is none or it can't be
  /// read (never throws: a broken pack must not stop the app starting).
  static Future<DemoPack> load(AssetBundle bundle) async {
    final String source;
    try {
      source = await bundle.loadString(manifestAsset, cache: false);
    } catch (_) {
      return empty;
    }
    try {
      // Only a pack with entries needs to know what is bundled.
      final hasEntries = switch (jsonDecode(source)) {
        {'exercises': final Map<String, Object?> e} => e.isNotEmpty,
        _ => false,
      };
      final bundled = hasEntries
          ? (await AssetManifest.loadFromAssetBundle(bundle)).listAssets().toSet()
          : const <String>{};
      final pack = DemoPack.parse(source, bundled: bundled);
      for (final p in pack.problems) {
        debugPrint('Demo pack: $p');
      }
      return pack;
    } catch (e) {
      debugPrint('Demo pack ignored: $e');
      return empty;
    }
  }

  static bool _licenceAdded = false;

  /// Puts the pack's [licence] on the app's licence page (once a run).
  void registerLicence() {
    final text = licence;
    if (text == null || _licenceAdded) return;
    _licenceAdded = true;
    LicenseRegistry.addLicense(() async* {
      yield LicenseEntryWithLineBreaks([name ?? 'Exercise demo pack'], text);
    });
  }

  static String? _baseUrl(String? raw, List<String> problems) {
    if (raw == null) return null;
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      problems.add('"baseUrl" must be an https address: $raw');
      return null;
    }
    return raw.endsWith('/') ? raw : '$raw/';
  }

  static DemoMedia _entry(
    Object? spec, {
    required String? baseUrl,
    required Set<String> bundled,
  }) {
    DemoSource source(Object? ref) => _source(ref, baseUrl: baseUrl, bundled: bundled);
    if (spec is String) spec = {'file': spec};
    if (spec is! Map<String, Object?>) {
      throw const FormatException('expected a file name or an object');
    }
    final thumbnail = spec['thumbnail'] == null ? null : source(spec['thumbnail']);
    final focus = _focus(spec['focus']);
    final ratio = spec['aspectRatio'];
    if (ratio != null && (ratio is! num || ratio < 0.25 || ratio > 4)) {
      throw FormatException('"aspectRatio" must be a number from 0.25 to 4: $ratio');
    }
    final aspectRatio = (ratio as num?)?.toDouble();
    final frames = spec['frames'];
    final file = spec['file'];
    if ((frames == null) == (file == null)) {
      throw const FormatException('give either "file" or "frames"');
    }
    final kind = spec['kind'] ?? (frames != null ? 'frames' : _kindOf(file));
    switch (kind) {
      case 'frames':
        final list = frames ?? [file];
        if (list is! List || list.isEmpty || list.length > maxFrames) {
          throw const FormatException('"frames" must list 1 to $maxFrames files');
        }
        return DemoFrames(
          [for (final f in list) source(f)],
          aspectRatio: aspectRatio ?? DemoFrames.datasetAspectRatio,
          thumbnail: thumbnail,
          focus: focus,
          fromPack: true,
        );
      case 'animation':
        if (file == null) throw const FormatException('an animation is one "file"');
        return DemoAnimation(source(file),
            aspectRatio: aspectRatio ?? 1, thumbnail: thumbnail, focus: focus, fromPack: true);
      case 'video':
        if (file == null) throw const FormatException('a video is one "file"');
        return DemoVideo(source(file),
            aspectRatio: aspectRatio ?? 1, thumbnail: thumbnail, focus: focus, fromPack: true);
      default:
        throw FormatException('unknown "kind": $kind');
    }
  }

  /// The kind a file's extension says it is.
  static String _kindOf(Object? file) {
    if (file is! String) throw const FormatException('"file" must be a file name');
    final dot = file.lastIndexOf('.');
    final ext = dot < 0 ? '' : file.substring(dot + 1).toLowerCase().split('?').first;
    if (_animationExtensions.contains(ext)) return 'animation';
    if (_videoExtensions.contains(ext)) return 'video';
    if (_stillExtensions.contains(ext)) return 'frames';
    if (ext == 'webm') {
      throw const FormatException('WebM doesn\'t play on iPhone: use MP4 (H.264)');
    }
    throw FormatException('can\'t tell what "$file" is: add "kind"');
  }

  static Alignment _focus(Object? raw) {
    if (raw == null) return Alignment.center;
    if (raw is List && raw.length == 2 && raw.every((v) => v is num && v >= -1 && v <= 1)) {
      return Alignment((raw[0] as num).toDouble(), (raw[1] as num).toDouble());
    }
    throw FormatException('"focus" must be [x, y], each from -1 to 1: $raw');
  }

  static DemoSource _source(
    Object? ref, {
    required String? baseUrl,
    required Set<String> bundled,
  }) {
    if (ref is! String || ref.trim().isEmpty) {
      throw const FormatException('a file name must be text');
    }
    final name = ref.trim();
    if (name.startsWith('https://')) {
      final uri = Uri.tryParse(name);
      if (uri == null || uri.host.isEmpty) throw FormatException('not an address: $name');
      return DemoDownload(
        url: name,
        cachePath: '$cacheFolder/${_safe(uri.host)}${_safePath('/${uri.pathSegments.join('/')}')}',
      );
    }
    if (name.contains('://')) throw FormatException('only https addresses download: $name');
    if (name.startsWith('/') ||
        name.contains('\\') ||
        name.split('/').any((s) => s.isEmpty || s == '.' || s == '..')) {
      throw FormatException('a file name must stay inside the pack: $name');
    }
    if (bundled.contains('$folder$name')) return DemoAsset('$folder$name');
    if (baseUrl == null) {
      throw FormatException('$name is not in $folder and the pack has no "baseUrl"');
    }
    return DemoDownload(
      url: baseUrl + Uri.encodeFull(name),
      cachePath: '$cacheFolder/${_safePath('/$name').substring(1)}',
    );
  }

  /// Each path segment with anything but letters, digits, `.`, `_` and `-`
  /// replaced, so a cached file can't land outside the pack's folder.
  static String _safePath(String path) => [
        for (final s in path.split('/'))
          if (s.isNotEmpty && s != '.' && s != '..') _safe(s),
      ].map((s) => '/$s').join();

  static String _safe(String s) => s.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
}
