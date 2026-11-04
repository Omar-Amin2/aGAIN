import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/foundation.dart';

import '../../cloud/cloud_bootstrap.dart';
import 'remote_config_settings.dart';

/// The two switches behind Coach (spec §14): one for everyone (the fleet) and
/// one per account, so it can go to a few accounts before anyone else.
abstract interface class CoachAccessSource {
  /// Whether Coach is on for the app at all.
  Future<bool> fleetEnabled();

  /// Whether [uid] is on the allow-list.
  Future<bool> accountAllowed(String uid);
}

/// Remote Config's `coach_enabled` (off unless someone turns it on) and the
/// existence of `coach_access/{uid}`, which only the console writes and the
/// owner can read (firestore.rules).
class FirebaseCoachAccessSource implements CoachAccessSource {
  FirebaseCoachAccessSource(this._cloud);

  final CloudBootstrap _cloud;

  @override
  Future<bool> fleetEnabled() async {
    if (!await _cloud.ready) return false;
    final config = FirebaseRemoteConfig.instance;
    // The shared setting, not a longer one of this class's own: see
    // RemoteConfigFetch.
    await config.setConfigSettings(RemoteConfigFetch.settings());
    await config.setDefaults(const {'coach_enabled': false});
    try {
      await config.fetchAndActivate();
    } catch (e) {
      // Offline or throttled: the value activated last time still holds.
      debugPrint("Couldn't fetch the coach switch: $e");
    }
    return config.getBool('coach_enabled');
  }

  @override
  Future<bool> accountAllowed(String uid) async {
    if (!await _cloud.ready) return false;
    final doc = await FirebaseFirestore.instance.doc('coach_access/$uid').get();
    return doc.exists;
  }
}

/// A [CoachAccessSource] for tests: no network.
class FakeCoachAccessSource implements CoachAccessSource {
  bool fleet = false;
  final allowed = <String>{};

  /// Every call throws, as if the network or the rules refused.
  bool fails = false;

  @override
  Future<bool> fleetEnabled() async {
    if (fails) throw StateError('offline');
    return fleet;
  }

  @override
  Future<bool> accountAllowed(String uid) async {
    if (fails) throw StateError('offline');
    return allowed.contains(uid);
  }
}
