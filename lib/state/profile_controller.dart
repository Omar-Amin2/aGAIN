import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';

import '../l10n/l10n.dart';
import '../models/public_profile.dart';
import '../services/cloud/avatar_storage.dart';
import '../services/cloud/photo_storage.dart';
import '../services/cloud/public_profiles.dart';
import 'account_controller.dart';
import 'backoff.dart';
import 'settings_controller.dart';

/// The signed-in account's own `profiles/{uid}` (spec §4), for the Profile
/// screen: what a linked coach or client sees of them. Follows the account:
/// signing out or in as someone else drops the last one's profile.
///
/// The name is required, because a cleared name couldn't be mirrored to the
/// profile (firestore.rules wants one). It is also the account's display name
/// and the phone's, so the lifter has one name, not three.
class ProfileController extends ChangeNotifier {
  ProfileController({required this.account, required this.profiles, required this.avatars, this.settings}) {
    account.addListener(_onAccount);
    _onAccount();
  }

  final AccountController account;
  final PublicProfiles profiles;
  final AvatarStorage avatars;

  /// The phone's name, kept equal to the profile's; none in tests that don't care.
  final SettingsController? settings;

  /// How long a call may take before it is given up as a failure (offline a
  /// Firestore write never completes); fields keep what was typed.
  static const timeout = Duration(seconds: 15);

  String? _uid;
  StreamSubscription<PublicProfile?>? _watch;
  PublicProfile? _profile;
  bool _loaded = false;
  final _backoff = Backoff();
  Timer? _retry;
  bool _busy = false;
  String? _error;
  bool _disposed = false;

  /// The profile as stored; null while there is none, or signed out.
  PublicProfile? get profile => _profile;

  /// Whether the stored profile (or its absence) has been read since signing
  /// in. Until then a save would be built from nothing and could drop the
  /// stored photo, so [save] and [setPhoto] write nothing.
  bool get loaded => _loaded;

  /// A save, photo upload or removal is running.
  bool get busy => _busy;

  /// Why the last call failed, in the app's language; null after a success.
  String? get error => _error;

  void clearError() {
    if (_error == null) return;
    _error = null;
    _notify();
  }

  void _onAccount() {
    final uid = account.status == AccountStatus.signedIn ? account.user?.uid : null;
    if (uid == _uid) return;
    _uid = uid;
    unawaited(_watch?.cancel());
    _watch = null;
    _retry?.cancel();
    _retry = null;
    _backoff.reset();
    _profile = null;
    _loaded = false;
    _error = null;
    if (uid != null) _listen(uid);
    _notify();
  }

  DateTime? _since;

  void _listen(String uid) {
    _since = clock.now();
    _watch = profiles.watch(uid).listen(
      (p) {
        _profile = p;
        _loaded = true;
        _notify();
      },
      // FlutterFire closes a watch after its error: without listening again,
      // the profile would stay as it was (or unread) until the next sign-in.
      // The last profile stays on screen meanwhile.
      onError: (Object e) {
        debugPrint('Profile not read: $e');
        _retryLater(uid);
      },
      onDone: () => _retryLater(uid),
    );
  }

  void _retryLater(String uid) {
    if (_retry != null || _disposed || _uid != uid) return;
    _retry = Timer(_backoff.next(_since), () {
      _retry = null;
      if (_disposed || _uid != uid) return;
      unawaited(_watch?.cancel());
      _listen(uid);
    });
  }

  /// Writes the whole profile, [name] included, and the account's display
  /// name with it. A blank field is cleared. False, with [error], when
  /// nothing was written: the screen keeps what was typed.
  Future<bool> save({
    required String name,
    String? whatsapp,
    String? phone,
    String? instagram,
    String? bio,
    String? gym,
  }) async {
    final uid = _uid;
    final trimmed = name.trim();
    if (uid == null) return _fail(tr('Sign in to save your profile.'));
    if (!_loaded) return _fail(_stillLoading());
    if (trimmed.isEmpty) return _fail(tr('Enter your name.'));
    final wa = _blankToNull(whatsapp);
    final ph = _blankToNull(phone);
    final waNumber = wa == null ? null : ProfileLimits.normalizePhone(wa);
    final phNumber = ph == null ? null : ProfileLimits.normalizePhone(ph);
    if ((wa != null && waNumber == null) || (ph != null && phNumber == null)) return _fail(tr('Enter the number with its country code, like +20 10…'));
    final handle = _blankToNull(instagram?.replaceFirst(RegExp(r'^\s*@'), ''));
    if (handle != null && !ProfileLimits.instagram.hasMatch(handle)) return _fail(tr('Use letters, numbers, dots and underscores, up to 30.'));
    final next = PublicProfile(
      uid: uid,
      name: trimmed,
      photoVersion: _profile?.photoVersion,
      whatsapp: waNumber,
      phone: phNumber,
      instagram: handle,
      bio: _blankToNull(bio),
      gym: _blankToNull(gym),
      // The save replaces the document: the unit, tz and coaching roles stay.
      unit: settings?.unit ?? _profile?.unit,
      tz: _profile?.tz,
      isCoach: _profile?.isCoach ?? false,
      isClient: _profile?.isClient ?? false,
    );
    return _run(() async {
      await profiles.save(next);
      _profile = next;
      // Quiet, like the rest of the name: the profile is what must be saved.
      await account.saveName(trimmed);
      await settings?.setDisplayName(trimmed);
    }, tr('Couldn\'t save your profile. Check your connection and try again.'));
  }

  /// Uploads [file] as the next photo version, then points the profile at it.
  /// The upload deletes the older versions, so if the save after it fails the
  /// profile still names a photo that is gone (the initial shows) until the
  /// lifter tries again.
  Future<bool> setPhoto(XFile file) async {
    final uid = _uid;
    if (uid == null) return _fail(tr('Sign in to save your profile.'));
    if (!_loaded) return _fail(_stillLoading());
    final version = clock.now().millisecondsSinceEpoch;
    return _run(() async {
      await avatars.upload(uid, version, File(file.path));
      final base = _profile ?? PublicProfile(uid: uid, name: _fallbackName(), unit: settings?.unit);
      final next = base.copyWith(photoVersion: version);
      await profiles.save(next);
      _profile = next;
    }, tr('Couldn\'t save the photo. Check your connection and try again.'));
  }

  /// Sets whether this signed-in account is registered as a coach and/or client.
  Future<bool> setRoles({bool? isCoach, bool? isClient}) async {
    final uid = _uid;
    if (uid == null) return _fail(tr('Sign in to save your profile.'));
    if (!_loaded) return _fail(_stillLoading());
    final base = _profile ?? PublicProfile(uid: uid, name: _fallbackName(), unit: settings?.unit);
    final next = base.copyWith(isCoach: isCoach, isClient: isClient);
    if (next == _profile) return true;
    return _run(() async {
      await profiles.save(next);
      _profile = next;
    }, tr('Couldn\'t save your profile. Check your connection and try again.'));
  }

  /// Takes the photo off the profile, then deletes the files; the profile
  /// goes first so nobody is pointed at a photo that is gone.
  Future<bool> removePhoto() async {
    final uid = _uid;
    final current = _profile;
    if (uid == null) return _fail(tr('Sign in to save your profile.'));
    if (current == null || current.photoVersion == null) return true;
    return _run(() async {
      final next = current.without(photoVersion: true);
      await profiles.save(next);
      _profile = next;
      try {
        await avatars.deleteAll(uid);
      } on PhotoStorageException catch (e) {
        debugPrint('Old photos not deleted: $e');
      }
    }, tr('Couldn\'t remove the photo. Check your connection and try again.'));
  }

  static String _stillLoading() => tr('Your profile is still loading. Try again in a moment.');

  /// A name for a first profile that starts with a photo, before the lifter
  /// has typed one: the profile needs one (firestore.rules).
  String _fallbackName() {
    final phone = settings?.displayName.trim() ?? '';
    if (phone.isNotEmpty) return phone;
    final label = account.user?.label.trim() ?? '';
    return label.isNotEmpty ? label : tr('Lifter');
  }

  Future<bool> _run(Future<void> Function() body, String failure) async {
    if (_busy) return false;
    _busy = true;
    _error = null;
    _notify();
    try {
      // Firestore's set waits for the server and so never ends offline.
      await body().timeout(timeout);
      return true;
    } catch (e) {
      debugPrint('Profile call failed: $e');
      _error = failure;
      return false;
    } finally {
      _busy = false;
      _notify();
    }
  }

  bool _fail(String message) {
    _error = message;
    _notify();
    return false;
  }

  static String? _blankToNull(String? s) {
    final t = s?.trim();
    return t == null || t.isEmpty ? null : t;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    account.removeListener(_onAccount);
    _retry?.cancel();
    unawaited(_watch?.cancel());
    super.dispose();
  }
}
