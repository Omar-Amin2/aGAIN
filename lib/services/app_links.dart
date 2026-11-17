import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Where invite links come from: a coach's `https://againgym.web.app/c/CODE`
/// opened from a message or the camera (iOS Universal Links, Android App
/// Links). An interface, so tests hand links over without a platform.
abstract interface class AppLinkSource {
  /// Links opened while the app runs.
  Stream<Uri> get links;

  /// The link the app was opened with, once (null when none). Also tells the
  /// platform the app is ready: from then on links come through [links].
  Future<Uri?> takeInitial();
}

/// The platform's, through the `workout_tracker/app_links` method channel
/// (`MainActivity.kt`, `AppDelegate.swift`):
/// - Dart → platform `takeLink`: the launch URL or null, once.
/// - Platform → Dart `link`: each later URL, as a string.
///
/// The platform forwards only `https://againgym.web.app/c/…`; whether the
/// path holds a code is `CoachApi.codeFrom`'s to say.
class MethodChannelAppLinks implements AppLinkSource {
  /// [channel] stands in for the platform's (tests).
  MethodChannelAppLinks({MethodChannel? channel}) : _channel = channel ?? MethodChannelAppLinks.channel;

  static const channel = MethodChannel('workout_tracker/app_links');
  static const takeMethod = 'takeLink';
  static const linkMethod = 'link';

  final MethodChannel _channel;
  final _links = StreamController<Uri>.broadcast();
  bool _listening = false;

  void _listen() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method != linkMethod) throw MissingPluginException('No ${call.method}');
      final uri = _parse(call.arguments);
      if (uri == null) {
        debugPrint('App link: unreadable message ${call.arguments}');
      } else {
        _links.add(uri);
      }
    });
  }

  static Uri? _parse(Object? raw) => raw is String ? Uri.tryParse(raw) : null;

  @override
  Stream<Uri> get links {
    _listen();
    return _links.stream;
  }

  @override
  Future<Uri?> takeInitial() async {
    // The handler first: a link opened right after this call comes through it.
    _listen();
    try {
      return _parse(await _channel.invokeMethod<Object?>(takeMethod));
    } on MissingPluginException {
      // No channel on this platform (desktop, a test).
      return null;
    } catch (e) {
      debugPrint('App link: $e');
      return null;
    }
  }

  /// Stops listening (the app's run is over).
  Future<void> dispose() async {
    if (_listening) _channel.setMethodCallHandler(null);
    await _links.close();
  }
}

/// For tests: [open] is a link opened while the app runs, [initial] the one
/// it was opened with.
class FakeAppLinks implements AppLinkSource {
  FakeAppLinks({this.initial});

  /// What [takeInitial] answers, once.
  Uri? initial;

  /// How often the app asked for the launch link.
  int takes = 0;

  final _links = StreamController<Uri>.broadcast();

  @override
  Stream<Uri> get links => _links.stream;

  @override
  Future<Uri?> takeInitial() async {
    takes++;
    final first = initial;
    initial = null;
    return first;
  }

  void open(Uri uri) => _links.add(uri);
}
