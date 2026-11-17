import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The user's agreement to cloud backup (Egypt PDPL and GDPR basics,
/// money.md §3.9). Workout data is treated as possibly health-related, so it
/// needs an explicit opt-in; body measurements need a second, separate one.
///
/// Kept on the device here. The sync engine mirrors it into
/// `users/{uid}.consent` (`{cloudAt, bodyDataAt, version, changedAt}`, epoch
/// ms; `photosAt` too, for progress-photo backup) with its uploads, and
/// uploads nothing without it. The copy in the
/// account is what another phone of the same account reads, so the lifter
/// agrees once per account, not once per phone ([AccountConsent],
/// [reconcileConsent]).
@immutable
class CloudConsent {
  const CloudConsent({
    required this.version,
    required this.cloudAt,
    this.bodyDataAt,
    this.photosAt,
    DateTime? changedAt,
  }) : _changedAt = changedAt;

  /// Bump when the consent text changes in substance: everyone is asked
  /// again, once per account (an agreement to the new text given on another
  /// phone of the account counts, [reconcileConsent]).
  ///
  /// - 1: the first text (P9 groundwork).
  /// - 2 (P9): the body-data switch covers every body measurement (body
  ///   weight, body fat and the tape measurements P8 added), which sync
  ///   uploads under it, not only height and body weight.
  static const currentVersion = 2;

  final int version;

  /// When the user agreed to back up workout data.
  final DateTime cloudAt;

  /// When the user agreed to include body measurements; null = not.
  final DateTime? bodyDataAt;

  /// When the user turned on progress-photo backup (Pro, `PhotoBackup`);
  /// null = not. Its own switch, off by default: body photos are the most
  /// sensitive thing the app holds. Not part of the versioned text (the
  /// switch says what it does where it is), so it needs no new version.
  final DateTime? photosAt;

  final DateTime? _changedAt;

  /// When the lifter last decided something about backup (agreed, switched
  /// body data on or off, agreed to a newer text), on any phone. When two
  /// phones disagree, the later decision wins ([merge]). An agreement saved
  /// before phones compared them has none and counts from its latest date.
  DateTime get changedAt => _changedAt ?? _later(cloudAt, bodyDataAt);

  /// The [changedAt] of a choice made before the account's own agreement
  /// was known (`AccountController.recordConsent`'s `beforeAccountKnown`):
  /// older than any decision, so the account's body-data and photo choices
  /// win the merge, and it stands only where the account has none.
  static final undecided = DateTime.fromMillisecondsSinceEpoch(0);

  /// When this phone last agreed or decided: [changedAt], or [cloudAt] for
  /// an agreement whose body-data choice is [undecided]. A withdrawal on
  /// another phone before it clears it; one after it doesn't.
  DateTime get decidedAt => _later(changedAt, cloudAt);

  bool get isCurrent => version >= currentVersion;
  bool get includesBodyData => bodyDataAt != null;
  bool get includesPhotos => photosAt != null;

  /// The shape the security rules accept for `users/{uid}.consent`.
  /// `photosAt` only while on: the rules from before photo backup refuse the
  /// key, null too, and every upload carries this map, so a build ahead of
  /// them would sync nothing. The map is replaced whole, and a missing key
  /// reads as off.
  Map<String, Object?> toFirestore() => {
    'cloudAt': cloudAt.millisecondsSinceEpoch,
    'bodyDataAt': bodyDataAt?.millisecondsSinceEpoch,
    if (photosAt case final t?) 'photosAt': t.millisecondsSinceEpoch,
    'version': version,
    'changedAt': changedAt.millisecondsSinceEpoch,
  };

  /// Whether [other] says the same thing (its [changedAt] aside). Times
  /// compare as epoch ms: one read back from the account or the
  /// preferences is local time, whatever it was written as.
  bool sameTermsAs(CloudConsent other) =>
      other.version == version &&
      _ms(other.cloudAt) == _ms(cloudAt) &&
      _ms(other.bodyDataAt) == _ms(bodyDataAt) &&
      _ms(other.photosAt) == _ms(photosAt);

  static int? _ms(DateTime? t) => t?.millisecondsSinceEpoch;

  /// Two agreements of one account, from two phones, as one. The same
  /// answer whichever phone computes it ([merge] of a and b is [merge] of b
  /// and a), so every phone and the account end up agreeing:
  /// - the agreement to the newer text wins (its version and date); for the
  ///   same text, the first agreement's date stays;
  /// - body data follows the later decision ([changedAt]); a tie switches it
  ///   off, the choice that shares less. Photo backup does the same.
  static CloudConsent merge(CloudConsent a, CloudConsent b) {
    final text = a.version != b.version
        ? (a.version > b.version ? a : b)
        : (b.cloudAt.isBefore(a.cloudAt) ? b : a);
    final byTime = a.changedAt.compareTo(b.changedAt);
    DateTime? later(DateTime? x, DateTime? y) {
      if (byTime != 0) return byTime > 0 ? x : y;
      if (x == null || y == null) return null;
      return x.isBefore(y) ? x : y;
    }

    return CloudConsent(
      version: text.version,
      cloudAt: text.cloudAt,
      bodyDataAt: later(a.bodyDataAt, b.bodyDataAt),
      photosAt: later(a.photosAt, b.photosAt),
      changedAt: byTime >= 0 ? a.changedAt : b.changedAt,
    );
  }

  static DateTime _later(DateTime a, DateTime? b) => b != null && b.isAfter(a) ? b : a;

  @override
  bool operator ==(Object other) =>
      other is CloudConsent && sameTermsAs(other) && _ms(other.changedAt) == _ms(changedAt);

  @override
  int get hashCode => Object.hash(version, _ms(cloudAt), _ms(bodyDataAt), _ms(photosAt), _ms(changedAt));

  @override
  String toString() =>
      'CloudConsent(v$version, ${cloudAt.millisecondsSinceEpoch}, body ${bodyDataAt?.millisecondsSinceEpoch}, '
      'photos ${photosAt?.millisecondsSinceEpoch}, changed ${changedAt.millisecondsSinceEpoch})';
}

/// The account's backup agreement, as `users/{uid}.consent` keeps it for
/// every phone of the account: given ([consent]), or turned off on one of
/// them ([withdrawnAt]: written after that phone erased the cloud copy, so
/// the others stop too instead of filling it again).
@immutable
class AccountConsent {
  const AccountConsent.given(CloudConsent this.consent) : withdrawnAt = null;
  const AccountConsent.withdrawn(DateTime this.withdrawnAt) : consent = null;

  final CloudConsent? consent;
  final DateTime? withdrawnAt;

  bool get isWithdrawn => withdrawnAt != null;

  /// When the decision this record holds was made.
  DateTime get changedAt => consent?.changedAt ?? withdrawnAt!;

  /// The shape the security rules accept for `users/{uid}.consent`.
  Map<String, Object?> toFirestore() =>
      consent?.toFirestore() ??
      {
        'withdrawnAt': withdrawnAt!.millisecondsSinceEpoch,
        'changedAt': withdrawnAt!.millisecondsSinceEpoch,
      };

  /// Reads `users/{uid}.consent`; null when it is missing or can't be read
  /// (an agreement nobody can read counts as none, so the lifter is asked).
  static AccountConsent? fromFirestore(Object? value) {
    if (value is! Map) return null;
    DateTime? at(String key) {
      final v = value[key];
      return v is int ? DateTime.fromMillisecondsSinceEpoch(v) : null;
    }

    final version = value['version'];
    final cloudAt = at('cloudAt');
    if (version is int && cloudAt != null) {
      return AccountConsent.given(CloudConsent(
        version: version,
        cloudAt: cloudAt,
        bodyDataAt: at('bodyDataAt'),
        photosAt: at('photosAt'),
        changedAt: at('changedAt'),
      ));
    }
    final withdrawnAt = at('withdrawnAt');
    return withdrawnAt == null ? null : AccountConsent.withdrawn(withdrawnAt);
  }

  @override
  bool operator ==(Object other) =>
      other is AccountConsent &&
      other.consent == consent &&
      other.withdrawnAt?.millisecondsSinceEpoch == withdrawnAt?.millisecondsSinceEpoch;

  @override
  int get hashCode => Object.hash(consent, withdrawnAt?.millisecondsSinceEpoch);

  @override
  String toString() => isWithdrawn ? 'AccountConsent(withdrawn $withdrawnAt)' : 'AccountConsent($consent)';
}

/// What a phone does with its own agreement and the account's
/// ([reconcileConsent]).
sealed class ConsentDecision {
  const ConsentDecision();
}

/// This phone's agreement stands; the next upload writes it to the account.
class KeepConsent extends ConsentDecision {
  const KeepConsent();
}

/// Use [consent] from now on: given, changed or agreed to a newer text on
/// another phone of the account (or this phone's and the account's merged).
class AdoptConsent extends ConsentDecision {
  const AdoptConsent(this.consent);
  final CloudConsent consent;
}

/// Backup was turned off on another phone after this phone last decided:
/// it stops here too, and the agreement on this phone goes.
class ConsentWithdrawnElsewhere extends ConsentDecision {
  const ConsentWithdrawnElsewhere(this.at);
  final DateTime at;
}

/// No current agreement here or in the account: ask on this phone.
/// [outdated]: this phone (or the account) agreed to an older text, so the
/// question is "we've updated what backup covers".
class AskForConsent extends ConsentDecision {
  const AskForConsent({required this.outdated});
  final bool outdated;
}

/// How this phone's agreement ([local]) and the account's ([account], from
/// `users/{uid}`) come together (decisions.md, P9 chunk p9d):
/// - a second phone signing in takes the account's agreement, so the lifter
///   isn't asked twice;
/// - a newer consent text asks once: until one phone of the account agrees
///   to it, then the others take that agreement;
/// - the later decision wins (body data on or off, backup turned off), and
///   the merge is the same on every phone ([CloudConsent.merge]).
ConsentDecision reconcileConsent(CloudConsent? local, AccountConsent? account) {
  if (account == null) {
    if (local == null) return const AskForConsent(outdated: false);
    return local.isCurrent ? const KeepConsent() : const AskForConsent(outdated: true);
  }
  final remote = account.consent;
  if (remote == null) {
    final withdrawnAt = account.withdrawnAt!;
    if (local == null) return const AskForConsent(outdated: false);
    if (!local.decidedAt.isAfter(withdrawnAt)) return ConsentWithdrawnElsewhere(withdrawnAt);
    return local.isCurrent ? const KeepConsent() : const AskForConsent(outdated: true);
  }
  if (local == null) {
    return remote.isCurrent ? AdoptConsent(remote) : const AskForConsent(outdated: false);
  }
  final merged = CloudConsent.merge(local, remote);
  if (!merged.isCurrent) return const AskForConsent(outdated: true);
  return merged == local ? const KeepConsent() : AdoptConsent(merged);
}

/// Reads and writes [CloudConsent] in SharedPreferences.
class CloudConsentStore {
  CloudConsentStore(this._prefs);

  static const _kVersion = 'consent.version';
  static const _kCloudAt = 'consent.cloudAt';
  static const _kBodyDataAt = 'consent.bodyDataAt';
  static const _kPhotosAt = 'consent.photosAt';
  static const _kChangedAt = 'consent.changedAt';

  final SharedPreferences _prefs;

  CloudConsent? read() {
    final version = _prefs.getInt(_kVersion);
    final cloudAt = _prefs.getInt(_kCloudAt);
    if (version == null || cloudAt == null) return null;
    DateTime? at(String key) {
      final ms = _prefs.getInt(key);
      return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
    }

    return CloudConsent(
      version: version,
      cloudAt: DateTime.fromMillisecondsSinceEpoch(cloudAt),
      bodyDataAt: at(_kBodyDataAt),
      photosAt: at(_kPhotosAt),
      changedAt: at(_kChangedAt),
    );
  }

  Future<void> save(CloudConsent consent) async {
    await _prefs.setInt(_kVersion, consent.version);
    await _prefs.setInt(_kCloudAt, consent.cloudAt.millisecondsSinceEpoch);
    await _prefs.setInt(_kChangedAt, consent.changedAt.millisecondsSinceEpoch);
    final body = consent.bodyDataAt;
    if (body == null) {
      await _prefs.remove(_kBodyDataAt);
    } else {
      await _prefs.setInt(_kBodyDataAt, body.millisecondsSinceEpoch);
    }
    final photos = consent.photosAt;
    if (photos == null) {
      await _prefs.remove(_kPhotosAt);
    } else {
      await _prefs.setInt(_kPhotosAt, photos.millisecondsSinceEpoch);
    }
  }

  /// Withdraws consent (after account deletion, or when the user asks).
  Future<void> clear() async {
    await _prefs.remove(_kVersion);
    await _prefs.remove(_kCloudAt);
    await _prefs.remove(_kBodyDataAt);
    await _prefs.remove(_kPhotosAt);
    await _prefs.remove(_kChangedAt);
  }
}
