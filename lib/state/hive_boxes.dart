import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';

/// Points Hive at the app's documents folder (`app_flutter` on Android),
/// where each box is `<name>.hive`. Once, in `main`, before any box opens.
/// `AppStorage` lists every box, with what the erase and the backups do
/// with it.
Future<void> initHive() => Hive.initFlutter();

/// A Hive box, and whether it is the empty in-memory stand-in for one that
/// couldn't be opened: nothing written to it outlives the launch.
typedef OpenedBox = ({Box<dynamic> box, bool inMemory});

/// Opens the Hive box [name] (after [initHive]). A box that can't
/// be opened (a damaged file) is replaced by an empty one held in memory,
/// so the app starts instead of stopping; the next launch tries the file
/// again. The caller learns which it got: a star kept for one launch is
/// harmless, a photo whose record is forgotten is not.
Future<OpenedBox> openBoxOrMemory(String name) async {
  try {
    return (box: await _openQuietly(name), inMemory: false);
  } catch (e) {
    debugPrint('Hive: could not open "$name", keeping it in memory: $e');
    return (
      box: await Hive.openBox<dynamic>('$name-memory', bytes: Uint8List(0)),
      inMemory: true,
    );
  }
}

/// `Hive.openBox`, without the second copy of a failure that hive 2.2.3
/// leaves on a future nobody awaits, which would surface as an uncaught
/// error after [openBoxOrMemory] has handled the first.
Future<Box<dynamic>> _openQuietly(String name) {
  final opened = Completer<Box<dynamic>>();
  void fail(Object e, StackTrace s) {
    if (!opened.isCompleted) opened.completeError(e, s);
  }

  runZonedGuarded(() async {
    try {
      opened.complete(await Hive.openBox<dynamic>(name));
    } catch (e, s) {
      fail(e, s);
    }
  }, fail);
  return opened.future;
}
