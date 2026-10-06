import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The user's agreement to cloud backup (Egypt PDPL and GDPR basics,
/// money.md §3.9). Workout data is treated as possibly health-related, so it
/// needs an explicit opt-in; body measurements need a second, separate one.
///
/// Kept on the device here. The sync engine mirrors it into
/// `users/{uid}.consent` (`{cloudAt, bodyDataAt, version}`, epoch ms) before
/// its first upload, and uploads nothing without it.
@immutable
class CloudConsent {
  const CloudConsent({required this.version, required this.cloudAt, this.bodyDataAt});

  /// Bump when the consent text changes in substance: everyone is asked again.
  static const currentVersion = 1;

  final int version;

  /// When the user agreed to back up workout data.
  final DateTime cloudAt;

  /// When the user agreed to include height and body weight; null = not.
  final DateTime? bodyDataAt;

  bool get isCurrent => version >= currentVersion;
  bool get includesBodyData => bodyDataAt != null;

  /// The shape the security rules accept for `users/{uid}.consent`.
  Map<String, Object?> toFirestore() => {
    'cloudAt': cloudAt.millisecondsSinceEpoch,
    'bodyDataAt': bodyDataAt?.millisecondsSinceEpoch,
    'version': version,
  };

  @override
  bool operator ==(Object other) =>
      other is CloudConsent &&
      other.version == version &&
      other.cloudAt == cloudAt &&
      other.bodyDataAt == bodyDataAt;

  @override
  int get hashCode => Object.hash(version, cloudAt, bodyDataAt);
}

/// Reads and writes [CloudConsent] in SharedPreferences.
class CloudConsentStore {
  CloudConsentStore(this._prefs);

  static const _kVersion = 'consent.version';
  static const _kCloudAt = 'consent.cloudAt';
  static const _kBodyDataAt = 'consent.bodyDataAt';

  final SharedPreferences _prefs;

  CloudConsent? read() {
    final version = _prefs.getInt(_kVersion);
    final cloudAt = _prefs.getInt(_kCloudAt);
    if (version == null || cloudAt == null) return null;
    final body = _prefs.getInt(_kBodyDataAt);
    return CloudConsent(
      version: version,
      cloudAt: DateTime.fromMillisecondsSinceEpoch(cloudAt),
      bodyDataAt: body == null ? null : DateTime.fromMillisecondsSinceEpoch(body),
    );
  }

  Future<void> save(CloudConsent consent) async {
    await _prefs.setInt(_kVersion, consent.version);
    await _prefs.setInt(_kCloudAt, consent.cloudAt.millisecondsSinceEpoch);
    final body = consent.bodyDataAt;
    if (body == null) {
      await _prefs.remove(_kBodyDataAt);
    } else {
      await _prefs.setInt(_kBodyDataAt, body.millisecondsSinceEpoch);
    }
  }

  /// Withdraws consent (after account deletion, or when the user asks).
  Future<void> clear() async {
    await _prefs.remove(_kVersion);
    await _prefs.remove(_kCloudAt);
    await _prefs.remove(_kBodyDataAt);
  }
}
