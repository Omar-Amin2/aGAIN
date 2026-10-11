import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../data/bundled_demos.dart';
import '../models/exercise.dart';
import 'demo_media.dart';

/// Exercise demos: the free-exercise-db start and end photos by default, or
/// a licensed pack's animation or video where one is installed
/// ([DemoPack]); each is a [DemoMedia] whatever it is made of.
///
/// The starter programs' frames ship with the app ([kBundledDemoFrames], in
/// `assets/demos/`, made by `tool/demos/bundle_demos.py`), so a beginner's
/// first workout shows them with no signal. Any other file is downloaded
/// once and kept in the app's documents folder, so demos keep working
/// offline afterwards. Lists show each exercise's first frame
/// ([thumbnailOnPhone]) when it is on the phone, and never wait for one.
class DemoService {
  DemoService(Directory dir, [http.Client? client]) : this.withOptions(dir, client: client);

  /// [pack] is the licensed demo pack (none by default). With
  /// [fetchThumbnails] a list thumbnail whose picture isn't on the phone
  /// downloads it in the background ([fetchThumbnail]); the app turns it
  /// on, tests leave it off so nothing downloads unasked.
  DemoService.withOptions(
    this._dir, {
    http.Client? client,
    this.pack = DemoPack.empty,
    this.fetchThumbnails = false,
  }) : _client = client ?? http.Client();

  static const baseUrl =
      'https://raw.githubusercontent.com/yuhonas/free-exercise-db/main/exercises/';
  static const folder = 'demos';

  /// Thumbnail downloads at once, and the most waiting: a fast scroll
  /// through the library fetches what is on screen, not all it passed.
  static const thumbnailWorkers = 3;
  static const thumbnailQueue = 24;

  /// After a download fails for want of a network, thumbnails stop asking
  /// for this long (a gym with no signal shouldn't retry on every scroll).
  static const offlinePause = Duration(minutes: 2);

  final Directory _dir;
  final http.Client _client;
  final Map<String, Future<File?>> _inFlight = {};

  /// The licensed demo pack; [DemoPack.empty] shows the dataset's photos.
  final DemoPack pack;

  final bool fetchThumbnails;

  static Future<DemoService> init() async {
    final pack = await DemoPack.load(rootBundle);
    pack.registerLicence();
    return DemoService.withOptions(
      Directory(p.join((await getApplicationDocumentsDirectory()).path, folder)),
      pack: pack,
      fetchThumbnails: true,
    );
  }

  /// The folder the files are kept in (kept out of iCloud backups).
  Directory get directory => _dir;

  /// Where a frame ([Exercise.demoImages] path) is downloaded from.
  static String urlFor(String path) => baseUrl + Uri.encodeFull(path);

  /// Where the app bundles frame [path] when it is one of
  /// [kBundledDemoFrames]: `Barbell_Squat/0.jpg` is
  /// `assets/demos/Barbell_Squat_0.webp` (asset folders don't include their
  /// subfolders, so the path is flattened).
  static String assetFor(String path) {
    final dot = path.lastIndexOf('.');
    final stem = dot > path.lastIndexOf('/') ? path.substring(0, dot) : path;
    return 'assets/demos/${stem.replaceAll('/', '_')}.webp';
  }

  static bool _bundled(String path) => kBundledDemoFrames.contains(path);

  /// Ticks each time a download lands, so a thumbnail showing its
  /// pictogram can show the picture instead.
  ValueListenable<int> get downloads => _downloads;
  final _downloads = ValueNotifier<int>(0);

  /// Cache paths known to be on the phone, so a list's thumbnails don't
  /// ask the file system on every build.
  final Set<String> _known = {};

  /// Thumbnail downloads waiting, oldest first ([fetchThumbnail]).
  final Map<String, DemoDownload> _waiting = {};
  int _fetching = 0;

  /// Paths whose server said no (gone, not allowed): thumbnails don't ask
  /// again this run. The player's Try again still does.
  final Set<String> _refused = {};
  DateTime? _offlineUntil;

  // ---------------------------------------------------------------------
  // What an exercise's demo is.

  /// [e]'s demos in the order the player tries them: the pack's, then the
  /// dataset's frames. Empty when it has neither (instructions only).
  List<DemoMedia> mediaFor(Exercise e) => [?pack.mediaFor(e.id), ?framesOf(e)];

  /// The dataset's start and end photos ([Exercise.demoImages]): bundled
  /// when the app ships them, downloaded otherwise.
  DemoFrames? framesOf(Exercise e) {
    if (e.demoImages.isEmpty) return null;
    return DemoFrames([
      for (final f in e.demoImages)
        _bundled(f) ? DemoAsset(assetFor(f)) : DemoDownload(url: urlFor(f), cachePath: f),
    ]);
  }

  /// The asset names of [e]'s frames when the app ships all of them; null
  /// otherwise (they are downloaded instead).
  List<String>? bundledAssets(Exercise e) {
    if (e.demoImages.isEmpty || !e.demoImages.every(_bundled)) return null;
    return [for (final f in e.demoImages) assetFor(f)];
  }

  // ---------------------------------------------------------------------
  // What is on the phone.

  File _local(String path) => File(p.join(_dir.path, path));

  bool _exists(String path) {
    if (_known.contains(path)) return true;
    if (!_local(path).existsSync()) return false;
    _known.add(path);
    return true;
  }

  bool _onPhone(String path) => _bundled(path) || _exists(path);

  /// Whether [source] can be shown now: bundled, or downloaded already.
  bool isOnPhone(DemoSource source) => switch (source) {
        DemoAsset() => true,
        DemoDownload(:final cachePath) => _exists(cachePath),
      };

  /// Whether every file [media] plays is on the phone.
  bool isReady(DemoMedia media) => media.sources.every(isOnPhone);

  /// The downloaded file of [source] (there or not).
  File fileOf(DemoDownload source) => _local(source.cachePath);

  /// [source] as an image, when it is on the phone; null while it isn't.
  ImageProvider? imageOf(DemoSource source) => switch (source) {
        DemoAsset(:final name) => AssetImage(name),
        DemoDownload() => isOnPhone(source) ? FileImage(fileOf(source)) : null,
      };

  /// Whether every frame of [e] is on the phone: bundled, or downloaded.
  bool isCached(Exercise e) => e.demoImages.isNotEmpty && e.demoImages.every(_onPhone);

  /// The still a list thumbnail of [e] can show now, without waiting: the
  /// pack's (its own thumbnail or first frame), else the dataset's first
  /// frame, bundled or downloaded. Null when none is on the phone.
  DemoStill? thumbnailOnPhone(Exercise e) {
    for (final m in mediaFor(e)) {
      final still = m.still;
      if (still != null && isOnPhone(still.source)) return still;
    }
    return null;
  }

  // ---------------------------------------------------------------------
  // Downloads.

  /// The files [prefetch] would download for [exercises]: their first demo's
  /// (the pack's, else the dataset's frames) that aren't on the phone, as
  /// paths in the demo folder (a dataset frame's is its own path).
  Set<String> missingFrames(Iterable<Exercise> exercises) => {
        for (final s in _prefetchSources(exercises))
          if (!isOnPhone(s)) s.cachePath,
      };

  Iterable<DemoDownload> _prefetchSources(Iterable<Exercise> exercises) sync* {
    for (final e in exercises) {
      final media = mediaFor(e);
      if (media.isNotEmpty) yield* media.first.files.whereType<DemoDownload>();
    }
  }

  /// Local files for the exercise's dataset frames, downloading any that
  /// are missing. Returns null if a frame can't be fetched (e.g. offline).
  Future<List<File>?> frames(Exercise e) async {
    if (e.demoImages.isEmpty) return const [];
    final files = await Future.wait(e.demoImages.map(
        (f) => _fetch(DemoDownload(url: urlFor(f), cachePath: f))));
    return files.contains(null) ? null : files.cast<File>();
  }

  /// Downloads whatever of [media] isn't on the phone. Completes with
  /// whether all of it is there now (false offline).
  Future<bool> download(DemoMedia media) async {
    final files = await Future.wait([
      for (final s in media.sources.whereType<DemoDownload>())
        if (!isOnPhone(s)) _fetch(s),
    ]);
    return !files.contains(null);
  }

  /// Best-effort background download, e.g. for every exercise in a routine
  /// so demos are ready in a gym with no signal: each exercise's first demo
  /// (the pack's, else the dataset's frames) and its thumbnail. Bundled
  /// files are skipped. Completes when every download has finished or
  /// failed; callers that don't show progress needn't wait.
  Future<void> prefetch(Iterable<Exercise> exercises) => Future.wait([
        for (final s in {..._prefetchSources(exercises)})
          if (!isOnPhone(s)) _fetch(s),
      ]);

  /// Asks for [e]'s thumbnail picture in the background when none is on
  /// the phone (with [fetchThumbnails]): the pack's still if it has one,
  /// else the dataset's first frame. Never waits; [downloads] ticks when it
  /// lands. Nothing is asked while offline ([offlinePause]) or for a file
  /// the server refused this run.
  void fetchThumbnail(Exercise e) {
    if (!fetchThumbnails || thumbnailOnPhone(e) != null) return;
    final until = _offlineUntil;
    if (until != null && clock.now().isBefore(until)) return;
    DemoDownload? wanted;
    for (final m in mediaFor(e)) {
      if (m.still?.source case final DemoDownload s) {
        wanted = s;
        break;
      }
    }
    if (wanted == null) return;
    final path = wanted.cachePath;
    if (_refused.contains(path) || _inFlight.containsKey(path)) return;
    // The newest ask goes first: it is what is on screen now.
    _waiting.remove(path);
    _waiting[path] = wanted;
    while (_waiting.length > thumbnailQueue) {
      _waiting.remove(_waiting.keys.first);
    }
    _startThumbnails();
  }

  void _startThumbnails() {
    while (_fetching < thumbnailWorkers && _waiting.isNotEmpty) {
      final path = _waiting.keys.last;
      final source = _waiting.remove(path)!;
      _fetching++;
      _fetch(source).whenComplete(() {
        _fetching--;
        _startThumbnails();
      });
    }
  }

  /// What a download may be: a captive portal's sign-in page answers 200
  /// with HTML, which must never be kept as a frame.
  static bool _isMedia(http.Response res) {
    final type = res.headers['content-type']?.toLowerCase();
    if (type == null || type.isEmpty) return true;
    return type.startsWith('image/') ||
        type.startsWith('video/') ||
        type.startsWith('application/octet-stream') ||
        type.startsWith('binary/octet-stream');
  }

  Future<File?> _fetch(DemoDownload source) {
    final path = source.cachePath;
    final file = _local(path);
    if (_exists(path)) return Future.value(file);
    return _inFlight.putIfAbsent(path, () async {
      try {
        final res = await _client
            .get(Uri.parse(source.url))
            .timeout(const Duration(seconds: 15));
        if (res.statusCode != 200 || !_isMedia(res)) {
          _refused.add(path);
          return null;
        }
        await file.parent.create(recursive: true);
        // Write to a temp name first so a failed write never looks cached.
        final tmp = File('${file.path}.part');
        await tmp.writeAsBytes(res.bodyBytes, flush: true);
        await tmp.rename(file.path);
        _known.add(path);
        _offlineUntil = null;
        _downloads.value++;
        return file;
      } catch (_) {
        // No network (or too slow): thumbnails wait a while before asking.
        _offlineUntil = clock.now().add(offlinePause);
        _waiting.clear();
        return null;
      } finally {
        _inFlight.remove(path);
      }
    });
  }
}
