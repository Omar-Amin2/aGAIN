/// One backed-up phone for a free account (decisions.md, "Free vs Pro,
/// revised before launch", 12 Oct; roadmap §5.1): a free account backs up
/// one phone, and signing in on another asks whether to make that one the
/// backed-up phone, with a restore. Live sync between several phones is
/// Pro (`ProController.earlyAccessUsable`, so everyone has it until Pro is
/// on sale).
///
/// Firestore keeps it in two places (firestore.rules):
/// - `users/{uid}`: `backupDevice` (the backed-up phone's install id, its
///   sync device id), `backupDeviceName` and `backupMovedAt` (ms). Every
///   sync reads this document anyway, so a phone learns at its next sync
///   that the backup moved, at no extra cost.
/// - `users/{uid}/devices/{installId}`: the account's phones (the
///   registry): [SyncDevice]'s name and platform, the app version, and
///   `lastSeenAt` (server time). Each phone writes its own at most once a
///   day; Back up & sync lists them ([AccountPhone]).
///
/// The phone named in the head is the backed-up one. While live sync is on
/// (Pro, or before Pro is on sale) every phone syncs, and each upload names
/// the phone it came from, so the head always names the phone used last.
/// When live sync ends, that phone keeps backing up and the others stop
/// at their next sync, keeping everything they have. Nothing is ever
/// deleted for it.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// This install as the registry and the head describe it.
@immutable
class SyncDevice {
  const SyncDevice({required this.name, required this.platform});

  /// The phone's model ("Google Pixel 7", "iPhone"), or '' when the phone
  /// doesn't say: the screens then name it by [platform]. Never the name
  /// the owner gave the phone, which is personal (money.md §3.9).
  final String name;

  /// [android], [ios] or [other].
  final String platform;

  static const android = 'android';
  static const ios = 'ios';
  static const other = 'other';

  /// What firestore.rules lets `platform` hold.
  static const platforms = {android, ios, other};

  /// The longest name the rules take.
  static const maxName = 64;

  /// "Google Pixel 7" from Android's `Build.MANUFACTURER` and `Build.MODEL`
  /// ("Google", "Pixel 7"); the maker once ("samsung", "SM-S918B" is
  /// "Samsung SM-S918B"; "OnePlus", "OnePlus 12" stays "OnePlus 12").
  static String modelName(Object? manufacturer, Object? model) {
    final m = model is String ? model.trim() : '';
    var make = manufacturer is String ? manufacturer.trim() : '';
    if (make.isNotEmpty) make = make[0].toUpperCase() + make.substring(1);
    final name = make.isEmpty || m.toLowerCase().startsWith(make.toLowerCase())
        ? m
        : m.isEmpty
        ? make
        : '$make $m';
    return name.length <= maxName ? name : name.substring(0, maxName);
  }

  @override
  bool operator ==(Object other) => other is SyncDevice && other.name == name && other.platform == platform;

  @override
  int get hashCode => Object.hash(name, platform);
}

/// `MainActivity.kt`'s device channel (the one Settings' exact-alarm row
/// asks for the Android version): `deviceModel` answers the maker and model.
const _deviceChannel = MethodChannel('workout_tracker/device');

/// This phone, for the registry: the model on Android (from the platform
/// channel, '' if it doesn't answer), "iPhone" or "iPad" on iOS (iOS gives
/// apps no model name; a short side of 600 points or more is an iPad, as
/// Flutter's own layouts judge it). Never throws.
Future<SyncDevice> describeThisPhone() async {
  switch (defaultTargetPlatform) {
    case TargetPlatform.android:
      try {
        final m = await _deviceChannel
            .invokeMapMethod<String, Object?>('deviceModel')
            .timeout(const Duration(seconds: 2));
        return SyncDevice(name: SyncDevice.modelName(m?['manufacturer'], m?['model']), platform: SyncDevice.android);
      } catch (e) {
        debugPrint('Phone model not known: $e');
        return const SyncDevice(name: '', platform: SyncDevice.android);
      }
    case TargetPlatform.iOS:
      final view = PlatformDispatcher.instance.implicitView;
      final side = view == null ? 0.0 : (view.physicalSize / view.devicePixelRatio).shortestSide;
      return SyncDevice(name: side >= 600 ? 'iPad' : 'iPhone', platform: SyncDevice.ios);
    default:
      return const SyncDevice(name: '', platform: SyncDevice.other);
  }
}

/// The account's backed-up phone, as `users/{uid}` names it.
@immutable
class BackupPhone {
  const BackupPhone({required this.deviceId, this.name = '', this.movedAtMs});

  /// Its install id (the sync device id its uploads carry).
  final String deviceId;

  /// [SyncDevice.name]; '' when not known.
  final String name;

  /// When it became the backed-up phone (ms), so a phone that lost the
  /// backup hears it once per move.
  final int? movedAtMs;

  /// Its fields in `users/{uid}`, always written together.
  static const headFields = ['backupDevice', 'backupDeviceName', 'backupMovedAt'];

  /// As stored: every field present, as the rules and `mergeFields` want.
  Map<String, Object?> toHead() =>
      {'backupDevice': deviceId, 'backupDeviceName': name, 'backupMovedAt': movedAtMs ?? 0};

  /// The phone [head] names, or null when it names none.
  static BackupPhone? fromHead(Map<String, Object?> head) {
    final id = head['backupDevice'];
    if (id is! String || id.isEmpty) return null;
    final name = head['backupDeviceName'];
    final at = head['backupMovedAt'];
    return BackupPhone(deviceId: id, name: name is String ? name : '', movedAtMs: at is int ? at : null);
  }

  @override
  bool operator ==(Object other) =>
      other is BackupPhone && other.deviceId == deviceId && other.name == name && other.movedAtMs == movedAtMs;

  @override
  int get hashCode => Object.hash(deviceId, name, movedAtMs);

  @override
  String toString() => 'BackupPhone($deviceId, "$name", $movedAtMs)';
}

/// A phone of the account's registry (`users/{uid}/devices/{id}`).
@immutable
class AccountPhone {
  const AccountPhone({required this.deviceId, required this.name, required this.platform, this.lastSeen});

  final String deviceId;
  final String name;
  final String platform;

  /// When it last synced (the server's time of its last registry write).
  final DateTime? lastSeen;

  /// Seen within [within] of [now]: a phone sold or reset months ago
  /// doesn't count among the phones that sync.
  bool seenSince(DateTime now, {Duration within = const Duration(days: 30)}) {
    final at = lastSeen;
    return at != null && now.difference(at) <= within;
  }
}

/// Writers of the account head that aren't phones (functions/src/mcp's
/// `deviceId`, the AI connector's routines; `coach`, a coach's program once
/// accepted): never the backed-up phone.
const nonPhoneWriters = {'mcp', 'coach'};

/// The `deviceId` a coach's accepted program is written as.
const coachDevice = 'coach';
