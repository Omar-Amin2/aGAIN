import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../cloud/cloud_bootstrap.dart';

/// Whether this phone shows the app's notifications.
enum PushPermission { granted, denied, notAsked }

/// What a coach push carries (plan 3): exactly `{type, linkId, targetId}`,
/// and the notification's own title and body when it had one. Never a set,
/// a weight or a note.
@immutable
class PushPayload {
  const PushPayload({required this.type, required this.linkId, this.targetId = '', this.title, this.body});

  final String type, linkId, targetId;
  final String? title, body;

  /// Null unless `type` and `linkId` are non-empty strings; a missing
  /// `targetId` is `''`.
  static PushPayload? fromData(Map<String, Object?> data, {String? title, String? body}) {
    final type = data['type'], linkId = data['linkId'], targetId = data['targetId'];
    if (type is! String || type.isEmpty || linkId is! String || linkId.isEmpty) return null;
    return PushPayload(
      type: type,
      linkId: linkId,
      targetId: targetId is String ? targetId : '',
      title: title,
      body: body,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PushPayload &&
      other.type == type &&
      other.linkId == linkId &&
      other.targetId == targetId &&
      other.title == title &&
      other.body == body;

  @override
  int get hashCode => Object.hash(type, linkId, targetId, title, body);

  @override
  String toString() => 'PushPayload($type, $linkId, $targetId)';
}

/// Firebase Cloud Messaging behind an interface, so tests run on
/// [FakePushMessaging]. Nothing here runs by itself: auto-init is off in
/// the manifest and Info.plist until [enable] (PushRegistrar calls it only
/// while Coach is on).
abstract interface class PushMessaging {
  /// The Android channel coach pushes post on (the manifest's default).
  static const channelId = 'coach';

  /// Set once the OS prompt was shown on this install: Android has no "not
  /// asked yet" of its own.
  static const permissionAskedKey = 'push.permissionAsked';

  /// Turns FCM on for this install (auto-init) and keeps iOS from showing a
  /// push while the app is open (the app shows its own).
  Future<void> enable();

  /// This install's FCM token; null while iOS has no APNs token yet.
  Future<String?> token();
  Stream<String> get tokenRefresh;

  /// Drops this install's token (no push reaches it) and turns auto-init off.
  Future<void> deleteToken();

  Future<PushPermission> permission();

  /// Whether the OS prompt would show now (Ruling Q5): on iOS while the
  /// permission is not determined; on Android while it isn't granted and
  /// this install never asked ([permissionAskedKey]).
  Future<bool> askable();

  /// Shows the OS prompt (Android 13+, iOS) and answers what the lifter chose.
  Future<PushPermission> requestPermission();

  /// Pushes that arrive while the app is open.
  Stream<PushPayload> get foreground;

  /// Pushes tapped while the app was in the background.
  Stream<PushPayload> get opened;

  /// The push whose tap launched the app, if one did.
  Future<PushPayload?> initial();

  /// Creates or renames the Android channel [channelId] in the app's
  /// language (importance high). Nothing on iOS.
  Future<void> nameChannel({required String name, required String description});
}

/// The real one, on FlutterFire. Every call waits for Firebase and fails
/// when it didn't start; the streams are empty then.
class FirebasePushMessaging implements PushMessaging {
  FirebasePushMessaging(this._cloud, this._prefs, {FlutterLocalNotificationsPlugin? notifications})
      : _notifications = notifications ?? FlutterLocalNotificationsPlugin();

  final CloudBootstrap _cloud;
  final SharedPreferences _prefs;
  final FlutterLocalNotificationsPlugin _notifications;

  static bool get _ios => defaultTargetPlatform == TargetPlatform.iOS;

  Future<FirebaseMessaging> _messaging() async {
    if (!await _cloud.ready) throw StateError('The cloud is unavailable.');
    return FirebaseMessaging.instance;
  }

  Stream<T> _whenReady<T>(Stream<T> Function() stream) async* {
    if (!await _cloud.ready) return;
    yield* stream();
  }

  static PushPayload? _payload(RemoteMessage m) =>
      PushPayload.fromData(m.data, title: m.notification?.title, body: m.notification?.body);

  static PushPermission _permissionOf(NotificationSettings s) => switch (s.authorizationStatus) {
        AuthorizationStatus.authorized || AuthorizationStatus.provisional => PushPermission.granted,
        AuthorizationStatus.denied || AuthorizationStatus.deniedPermanently => PushPermission.denied,
        AuthorizationStatus.notDetermined => PushPermission.notAsked,
      };

  @override
  Future<void> enable() async {
    final m = await _messaging();
    await m.setAutoInitEnabled(true);
    if (_ios) await m.setForegroundNotificationPresentationOptions(alert: false, badge: false, sound: false);
  }

  @override
  Future<String?> token() async {
    final m = await _messaging();
    if (_ios && await m.getAPNSToken() == null) return null;
    return m.getToken();
  }

  @override
  Stream<String> get tokenRefresh => _whenReady(() => FirebaseMessaging.instance.onTokenRefresh);

  @override
  Future<void> deleteToken() async {
    final m = await _messaging();
    await m.setAutoInitEnabled(false);
    await m.deleteToken();
  }

  @override
  Future<PushPermission> permission() async =>
      _permissionOf(await (await _messaging()).getNotificationSettings());

  @override
  Future<bool> askable() async {
    final status = await permission();
    if (_ios) return status == PushPermission.notAsked;
    return status != PushPermission.granted && !(_prefs.getBool(PushMessaging.permissionAskedKey) ?? false);
  }

  @override
  Future<PushPermission> requestPermission() async {
    final m = await _messaging();
    await _prefs.setBool(PushMessaging.permissionAskedKey, true);
    return _permissionOf(await m.requestPermission());
  }

  @override
  Stream<PushPayload> get foreground =>
      _whenReady(() => FirebaseMessaging.onMessage).map(_payload).where((p) => p != null).cast();

  @override
  Stream<PushPayload> get opened =>
      _whenReady(() => FirebaseMessaging.onMessageOpenedApp).map(_payload).where((p) => p != null).cast();

  @override
  Future<PushPayload?> initial() async {
    final message = await (await _messaging()).getInitialMessage();
    return message == null ? null : _payload(message);
  }

  @override
  Future<void> nameChannel({required String name, required String description}) async {
    final android =
        _notifications.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    // Android renames a channel in place; its importance stays as first made.
    await android?.createNotificationChannel(AndroidNotificationChannel(
      PushMessaging.channelId,
      name,
      description: description,
      importance: Importance.high,
    ));
  }
}

/// In memory, for tests: what the app asked for lands in [log].
class FakePushMessaging implements PushMessaging {
  /// What [token] answers; null as on an iOS phone without an APNs token yet.
  String? nextToken = 'fake-token';
  PushPermission state = PushPermission.notAsked;

  /// When set, [permission] throws it (an OS read that fails).
  Object? permissionError;

  /// What [askable] answers; [requestPermission] clears it.
  bool canAsk = true;

  /// The push that launched the app ([initial]).
  PushPayload? launchedWith;

  /// `enable`, `deleteToken`, `requestPermission`, `nameChannel <name>`.
  final log = <String>[];

  /// Runs inside [deleteToken] (a test's view of what happens meanwhile).
  void Function()? onDeleteToken;

  final _refresh = StreamController<String>.broadcast(sync: true);
  final _foreground = StreamController<PushPayload>.broadcast(sync: true);
  final _opened = StreamController<PushPayload>.broadcast(sync: true);

  /// FCM hands out a new token.
  void refreshToken(String token) {
    nextToken = token;
    _refresh.add(token);
  }

  /// A push arrives while the app is open.
  void receive(PushPayload p) => _foreground.add(p);

  /// A push is tapped while the app is in the background.
  void tap(PushPayload p) => _opened.add(p);

  @override
  Future<void> enable() async => log.add('enable');

  @override
  Future<String?> token() async => nextToken;

  @override
  Stream<String> get tokenRefresh => _refresh.stream;

  @override
  Future<void> deleteToken() async {
    log.add('deleteToken');
    onDeleteToken?.call();
  }

  @override
  Future<PushPermission> permission() async {
    final error = permissionError;
    if (error != null) throw error;
    return state;
  }

  @override
  Future<bool> askable() async => canAsk;

  @override
  Future<PushPermission> requestPermission() async {
    log.add('requestPermission');
    canAsk = false;
    if (state == PushPermission.notAsked) state = PushPermission.granted;
    return state;
  }

  @override
  Stream<PushPayload> get foreground => _foreground.stream;

  @override
  Stream<PushPayload> get opened => _opened.stream;

  @override
  Future<PushPayload?> initial() async => launchedWith;

  @override
  Future<void> nameChannel({required String name, required String description}) async =>
      log.add('nameChannel $name');
}
