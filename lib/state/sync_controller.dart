import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../db/repositories/routine_repository.dart';
import '../db/repositories/session_repository.dart';
import '../models/goal.dart';
import '../models/program.dart';
import '../models/routine.dart';
import '../models/routine_exercise.dart';
import '../models/workout_session.dart';
import '../services/cloud/backup_phone.dart';
import '../services/cloud/cloud_consent.dart';
import '../services/cloud/network_watch.dart';
import '../services/cloud/set_order.dart';
import '../services/cloud/sync_engine.dart';
import '../services/cloud/sync_models.dart';
import '../services/cloud/sync_remote.dart';
import '../services/cloud/sync_schema.dart';
import 'account_controller.dart';
import 'body_store.dart';
import 'checkin_store.dart';
import 'goal_store.dart';
import 'history_store.dart';
import 'library_store.dart';
import 'routine_store.dart';
import 'workout_hooks.dart';

/// Where backup stands, for the status line (money.md §3.7).
enum BackupStatus {
  /// No account, or backup is off (no consent, an erase or a deletion
  /// still to finish): nothing runs.
  off,

  /// The sign-in ended by itself: "Backup paused: sign in again".
  needsSignIn,

  /// This phone's data belongs to another account than the one signed in;
  /// nothing syncs until the lifter merges it or erases it (money.md §3.8).
  needsChoice,

  /// Paused while "Erase all data" or a restore runs.
  held,

  /// A sync is running now.
  syncing,

  /// The last sync went through ([SyncController.pending] may still count
  /// changes held back, or refused ones).
  upToDate,

  /// The last sync couldn't reach the account (offline, quota, an error):
  /// changes wait on the phone and go up later.
  waiting,

  /// Without live sync (free, once Pro is on sale) the account backs up
  /// another phone ([SyncController.backupPhone]): this one keeps its
  /// workouts and doesn't sync until the lifter makes it the backed-up
  /// phone ([SyncController.backUpThisPhone]).
  otherPhone,
}

/// Something the lifter should hear about once, from a sync (the widgets
/// word it: `SyncFeedback`).
sealed class SyncNotice {
  const SyncNotice();
}

/// Routines whose edit here lost to a newer one from another phone ("'Push
/// Day' was updated from your other phone").
class RoutinesUpdatedNotice extends SyncNotice {
  const RoutinesUpdatedNotice(this.names);
  final List<String> names;
}

/// A workout in progress here that another phone continued ([deleted]:
/// deleted). Its screen closes.
class WorkoutMovedNotice extends SyncNotice {
  const WorkoutMovedNotice(this.sessionId, {required this.deleted});
  final String sessionId;
  final bool deleted;
}

/// After merging this phone into an account: routines that are now there
/// twice (the same name and exercises), which [SyncController.removeDuplicateRoutines]
/// tidies up.
class DuplicateRoutinesNotice extends SyncNotice {
  const DuplicateRoutinesNotice(this.count);
  final int count;
}

/// The consent text changed since this phone agreed, and no phone of the
/// account has agreed to the new one yet: backup is paused until the lifter
/// reads it and agrees (shown once per account and text).
class ConsentNeededNotice extends SyncNotice {
  const ConsentNeededNotice();
}

/// Backup was turned off on another phone of the account (its cloud copy
/// erased there), so this phone stopped backing up too.
class BackupTurnedOffNotice extends SyncNotice {
  const BackupTurnedOffNotice();
}

/// This phone was the backed-up one, and the account backs up [to] now
/// (taken there, or live sync ended and [to] was used last). Everything
/// stays here. Once per move.
class BackupMovedNotice extends SyncNotice {
  const BackupMovedNotice(this.to);
  final BackupPhone to;
}

/// Where the check of the account's agreement stands
/// ([SyncController.consentCheck]): the phone has no current agreement of
/// its own, and asks `users/{uid}` whether the lifter gave one on another
/// phone.
enum ConsentCheck {
  /// Nothing to check, or the last check answered.
  idle,
  checking,

  /// The account couldn't be reached (offline); retried when the network
  /// or the app comes back.
  failed,
}

/// Whether "Remove workouts from this phone" may be offered at sign-out
/// (money.md §3.8): only when nothing would be lost.
@immutable
class RemovalCheck {
  const RemovalCheck({required this.attached, required this.pending, required this.bodyDataNotBackedUp});

  /// The phone backs up to the signed-in account.
  final bool attached;

  /// Changes not uploaded yet ([SyncEngine.pendingCount]).
  final int pending;

  /// Body measurements are on the phone but not in the account (their own
  /// consent is off), so removing them would lose them.
  final bool bodyDataNotBackedUp;

  bool get allowed => attached && pending == 0 && !bodyDataNotBackedUp;
}

/// Runs sync for the app (money.md §3.7): an app-level lifecycle observer
/// (roadmap Appendix A) over [SyncEngine], following the account.
///
/// **When it syncs.** While [AccountController.backupEnabled]:
/// - when backup turns on (sign-in, consent given, "Keep my account"): the
///   database is bound to the account first (`attach`, merge), so guest
///   data goes up and the account comes down;
/// - back from the background: pull and push; into the background: push;
/// - when the network comes back (`connectivity_plus`);
/// - every [foregroundEvery] while the app is in front;
/// - [remoteSettle] after another device writes to the account while the
///   app is in front (an AI app through the MCP server, another phone): it
///   listens to the account's head, `users/{uid}`, one read per change;
/// - [afterSetDelay] after a set is stored (one push for a burst);
/// - at once on Finish;
/// - after a failure, again after the engine's backoff (in front only;
///   coming back from the background retries too).
///
/// Nothing waits on it: the app logs offline and sync catches up. One run
/// at a time; a trigger during a run asks for one more run after it.
///
/// **What it stops for.** Backup off pauses it (the engine stays bound to
/// the account through a lost sign-in, so nothing is lost meanwhile). The
/// account's sign-out, deletion and withdrawal stop the engine themselves
/// (`stopSync`) before they let go of the account. "Erase all data" and a
/// restore run inside [pausedWhile]. A refused sign-in ([SyncOutcome.accessDenied])
/// goes to [AccountController.syncAccessDenied], which asks to sign in
/// again when Firebase agrees it is gone.
///
/// **After a sync** the stores whose data changed reload, and what the
/// lifter must hear goes out on [notices]. The body-data switch is followed
/// too: turned off, the cloud copy of the body data is erased (retried
/// until it is); turned on, it is queued.
///
/// **One backed-up phone** without [liveSync] (free, once Pro is on sale;
/// `linkSyncToPro`): a phone the account doesn't back up stops at the head
/// ([BackupStatus.otherPhone]). A phone that never synced is asked once
/// ([backupChoiceDue]) whether to become the backed-up phone; one that was
/// it hears that the backup moved ([BackupMovedNotice]). Either becomes it
/// with [backUpThisPhone], which restores the account here. Live sync
/// turning on or off syncs at once.
///
/// **One agreement per account** (`reconcileConsent`). Signed in without a
/// current agreement of its own (a second phone, or a newer consent text),
/// the phone reads the account's from `users/{uid}` ([consentCheck]) and
/// takes it, so the lifter isn't asked twice; a newer text that no phone
/// has agreed to yet is asked once ([ConsentNeededNotice]). Every run then
/// settles this phone's agreement with the account's: a change made on
/// another phone (body data on or off, backup turned off) reaches this one.
class SyncController extends ChangeNotifier with WidgetsBindingObserver {
  SyncController({
    required this.engine,
    required this.account,
    required SessionRepository sessions,
    required LibraryStore library,
    required RoutineStore routines,
    required HistoryStore history,
    required GoalStore goals,
    BodyStore? body,
    CheckinStore? checkins,
    this.installId,
    NetworkWatch? network,
    SharedPreferences? prefs,
    DateTime Function()? now,
    Future<bool> Function()? bodyDataOnPhone,
    this.foregroundEvery = const Duration(minutes: 10),
    this.afterSetDelay = const Duration(seconds: 2),
    this.remoteSettle = const Duration(seconds: 3),
    this.troubleAfter = const Duration(hours: 24),
  }) : _sessions = sessions,
       _library = library,
       _routines = routines,
       _history = history,
       _goals = goals,
       _body = body,
       _checkins = checkins,
       _network = network,
       _prefs = prefs,
       _now = now ?? clock.now,
       _bodyDataOnPhone = bodyDataOnPhone {
    _lastSyncedAt = _readTime(kLastSyncedAt);
    _failingSince = _readTime(kFailingSince);
    _pausedSince = _readTime(kPausedSince);
    _duplicatesOffered = _prefs?.getBool(kDuplicatesOffered) ?? false;
    _duplicateProgramIds = {...?_prefs?.getStringList(kDuplicatePrograms)};
    _checkDuplicatesFor = _prefs?.getString(kCheckDuplicatesFor);
    _programsHere = {...?_prefs?.getStringList(kProgramsHere)};
    _bodyPurgeFor = _prefs?.getString(kBodyPurgePending);
  }

  final SyncEngine engine;
  final AccountController account;

  /// This install's id ([prepareInstall]); null when it couldn't be read,
  /// and every workout then counts as this phone's.
  final String? installId;

  final SessionRepository _sessions;
  final LibraryStore _library;
  final RoutineStore _routines;
  final HistoryStore _history;
  final GoalStore _goals;
  final BodyStore? _body;
  final CheckinStore? _checkins;
  final NetworkWatch? _network;
  final SharedPreferences? _prefs;
  final DateTime Function() _now;
  final Future<bool> Function()? _bodyDataOnPhone;

  /// How often it syncs while the app is in front.
  final Duration foregroundEvery;

  /// How long after a set is stored the push goes (so a burst is one push).
  final Duration afterSetDelay;

  /// How long after another device's write the pull goes (so an AI app
  /// writing several routines is one pull).
  final Duration remoteSettle;

  /// How long sync must fail, with changes waiting, or wait for the lifter
  /// ([needsAttention]), before Home shows its cloud-off icon ([showsTrouble],
  /// [showsPaused]).
  final Duration troubleAfter;

  /// When the last sync went through (epoch ms; this phone's bookkeeping,
  /// cleared by "Erase all data", never in a backup).
  static const kLastSyncedAt = 'sync.lastSyncedAt';

  /// Since when every sync has failed (epoch ms), so a day of failures
  /// shows across relaunches.
  static const kFailingSince = 'sync.failingSince';

  /// Since when backup has waited for the lifter ([needsAttention]; epoch
  /// ms), so a day of it shows across relaunches. Cleared by "Erase all
  /// data", never in a backup.
  static const kPausedSince = 'sync.pausedSince';

  /// The offer to remove what a merge left there twice stays open, across
  /// launches, until the lifter removes them or keeps them, or none are left
  /// ([offersDuplicates]). Cleared by "Erase all data", never in a backup.
  static const kDuplicatesOffered = 'sync.duplicatesOffered';

  /// The programs that offer counts as copies of each other ([duplicatePrograms]).
  static const kDuplicatePrograms = 'sync.duplicatePrograms';

  /// The account a merge still has to look for copies in, once it syncs,
  /// with the programs this phone had then ([kProgramsHere]): a free second
  /// phone's merge waits for Back up this phone or Pro, maybe past a
  /// relaunch. Cleared by "Erase all data", never in a backup.
  static const kCheckDuplicatesFor = 'sync.checkDuplicatesFor';
  static const kProgramsHere = 'sync.programsHere';

  /// The account whose cloud body data still has to be erased (the
  /// body-data switch was turned off and the erase hasn't finished). Under
  /// `account.`, which "Erase all data" keeps, like the account's other
  /// unfinished erase.
  static const kBodyPurgePending = 'account.bodyDataPurgePending';

  /// The account and consent text the lifter was last asked to agree to
  /// (`<uid>@<version>`), so a newer text asks once. Under `consent.`, which
  /// stays on this phone (no backup, kept by "Erase all data").
  static const kConsentAskedFor = 'consent.askedFor';

  /// The account this phone was asked about once whether to become its
  /// backed-up phone ([backupChoiceDue]), whatever the answer.
  static const kBackupAskedFor = 'sync.backupAskedFor';

  /// The move of the backup away from this phone last told
  /// ([BackupMovedNotice]: `<uid>|<phone>|<movedAt>`).
  static const kBackupMovedSeen = 'sync.backupMovedSeen';

  /// The account this phone last synced with: stopped later because the
  /// account backs up another phone, it was the backed-up one (or synced
  /// live), so the backup moved away from it.
  static const kBackedUpFor = 'sync.backedUpFor';

  // ---- state -----------------------------------------------------------------

  bool _started = false;
  bool _disposed = false;
  bool _background = false;
  bool? _online;
  int _holds = 0;
  bool _choiceNeeded = false;

  /// The account the controller last saw backing up, and its body-data
  /// consent then, to notice the switch moving.
  String? _activeUid;
  bool? _bodyConsent;

  /// Whether the agreement on this phone, current or not, last included
  /// body data: agreeing to a newer text without it switches body data off,
  /// so its cloud copy goes like any other switch-off.
  bool _bodyAgreed = false;

  /// The account whose cloud body data is still to be erased
  /// ([kBodyPurgePending], kept here too for a controller without prefs).
  String? _bodyPurgeFor;

  ConsentCheck _consentCheck = ConsentCheck.idle;
  Future<void>? _checkingConsent;

  /// The account whose agreement was looked up while this phone had none
  /// (once per sign-in; resuming the app looks again).
  String? _consentCheckedFor;

  Future<void>? _running;
  SyncDirection? _wanted;
  bool _wantIgnoreBackoff = false;
  bool _syncing = false;
  SyncProgress? _progress;

  SyncOutcome? _lastOutcome;
  DateTime? _lastSyncedAt;
  DateTime? _failingSince;
  DateTime? _pausedSince;

  /// Wakes Home once a pause has lasted [troubleAfter]: nothing else
  /// notifies while backup is off.
  Timer? _pausedTimer;
  int _pending = 0;
  int _rejected = 0;

  /// Set when the database is bound to the account, cleared by the first
  /// sync that goes through: the account's first download and the initial
  /// upload ([firstSyncPending]).
  bool _firstSyncPending = false;
  int _attachCount = 0;

  /// The bind ([attachCount]) whose first sync the sheet was shown for.
  int _firstSyncShownFor = 0;

  /// The run under way is a bind's first (not a retry after it failed);
  /// [_firstRunWanted]: the next run is (a bind made outside a run).
  bool _inFirstRun = false;
  bool _firstRunWanted = false;

  /// The account the last attach merged data this phone had into: once it
  /// has synced, look for routines that are now there twice. Kept
  /// ([kCheckDuplicatesFor]).
  String? _checkDuplicatesFor;
  bool _duplicatesOffered = false;
  Set<String> _duplicateProgramIds = const {};

  /// The programs this phone had when it merged: a starter program there
  /// twice counts as a copy only when one came from here and one from the
  /// account (installed on both phones), not when the lifter ran it twice.
  Set<String> _programsHere = const {};

  Timer? _periodic;
  Timer? _afterSet;
  Timer? _retry;
  StreamSubscription<bool>? _networkSub;

  /// Listening to the account's head ([SyncEngine.remoteChanges]) for
  /// [_watchedUid]; the subscription is null once it failed, until the app,
  /// the network or the account comes back.
  String? _watchedUid;
  StreamSubscription<void>? _remoteSub;
  Timer? _remoteSettled;
  final _notices = StreamController<SyncNotice>.broadcast();

  late final WorkoutHooks workoutHooks = SyncWorkoutHooks(this, _sessions);

  /// One-off messages for the lifter, as they happen.
  Stream<SyncNotice> get notices => _notices.stream;

  BackupStatus get status {
    if (account.needsReauth) return BackupStatus.needsSignIn;
    if (!account.backupEnabled) return BackupStatus.off;
    if (_choiceNeeded) return BackupStatus.needsChoice;
    if (_holds > 0) return BackupStatus.held;
    // A phone that doesn't back up isn't "Backing up…" while it checks.
    final otherPhone = _lastOutcome == SyncOutcome.otherPhoneBacksUp;
    if (_syncing && (!otherPhone || liveSync)) return BackupStatus.syncing;
    return switch (_lastOutcome) {
      null || SyncOutcome.synced || SyncOutcome.budgetExhausted || SyncOutcome.cancelled => BackupStatus.upToDate,
      SyncOutcome.ownerMismatch => BackupStatus.needsChoice,
      SyncOutcome.otherPhoneBacksUp => BackupStatus.otherPhone,
      _ => BackupStatus.waiting,
    };
  }

  bool get isSyncing => _syncing;

  /// What the running sync is doing (downloading, or uploading n of m).
  SyncProgress? get progress => _progress;

  /// How the last sync ended; null before the first one.
  SyncOutcome? get lastOutcome => _lastOutcome;

  DateTime? get lastSyncedAt => _lastSyncedAt;

  /// Since when every sync has failed; null when the last one went through.
  DateTime? get failingSince => _failingSince;

  /// Changes waiting to go up, after the last sync.
  int get pending => _pending;

  /// Changes the server refused for a reason other than a newer copy (a
  /// clock far ahead, a document too large). They stay queued and are
  /// retried; the screens say so rather than drop them silently.
  int get rejected => _rejected;

  /// Whether the phone has a network (false only once it said so).
  bool get online => _online ?? true;

  /// Whether the account's agreement is being looked up (the account screen
  /// says so instead of asking straight away).
  ConsentCheck get consentCheck => _consentCheck;

  /// The account's first download and the initial upload haven't finished
  /// yet ([attachCount] counts the binds, so a sheet shows once per bind).
  bool get firstSyncPending => _firstSyncPending;
  int get attachCount => _attachCount;

  /// Whether the account screen should open the first-sync sheet: a bind's
  /// first run is under way (the one right after sign-in or the merge-or-
  /// erase choice; not a later retry, which would pop a sheet unasked) and
  /// the sheet hasn't been shown for this bind yet ([markFirstSyncSheetShown]).
  bool get firstSyncSheetDue =>
      _inFirstRun && _syncing && _firstSyncPending && _firstSyncShownFor != _attachCount;

  void markFirstSyncSheetShown() => _firstSyncShownFor = _attachCount;

  /// Home's cloud-off icon: sync has failed for [troubleAfter] with changes
  /// waiting (money.md §3.7).
  bool get showsTrouble {
    final since = _failingSince;
    return account.backupEnabled &&
        since != null &&
        _pending > 0 &&
        _now().difference(since) >= troubleAfter;
  }

  /// Backup waits for something only the lifter can do: sign in again
  /// (nothing else says so), choose what happens to another account's
  /// workouts ("Not now" leaves it), or agree to a newer consent text
  /// (asked once, by a snackbar). Not while the account's agreement is
  /// being looked up: another phone's may still arrive. Settings' hub says
  /// it at once; Home after [troubleAfter] ([showsPaused]).
  bool get needsAttention =>
      account.needsReauth ||
      status == BackupStatus.needsChoice ||
      (account.isSignedIn && account.consentOutdated && _consentCheck != ConsentCheck.checking);

  /// Since when [needsAttention] has held; null when it doesn't.
  DateTime? get pausedSince => _pausedSince;

  /// Home's cloud-off icon for [needsAttention], after the same day as a
  /// failure (money.md §3.7): a "Not now" or a missed snackbar puts no nag
  /// on Home at once, but weeks of silence end after a day.
  bool get showsPaused {
    final since = _pausedSince;
    return needsAttention && since != null && _now().difference(since) >= troubleAfter;
  }

  /// The engine's start-up step (critic E9), before anything prunes or
  /// opens a workout: a database restored from another install takes this
  /// install's id. Returns the id, or null if it couldn't be read; never
  /// throws, so launch never waits on it.
  static Future<String?> prepareInstall(SyncEngine engine) async {
    try {
      await engine.prepare();
      return await engine.installIds.read();
    } catch (e) {
      debugPrint('Sync install id not ready: $e');
      return null;
    }
  }

  // ---- lifecycle -----------------------------------------------------------------

  /// Starts following the account, the app's lifecycle and the network.
  /// Safe to call more than once.
  void start() {
    if (_started || _disposed) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    account.addListener(_onAccount);
    _routines.addListener(_onRoutines);
    // A routine's (or program's) Undo wins over its own delete, signed in
    // or not yet (its tombstone would go up at sign-in), as a workout's does.
    _routines.forgetDeletes = (removed) => engine.forgetUnsentDeletes([
          for (final r in removed.routines) SyncKey(SyncEntity.routine, r['id'] as String),
          if (removed.program?['id'] case final String id) SyncKey(SyncEntity.program, id),
        ]);
    _goals.forgetDelete = (goal) => engine.forgetUnsentDeletes([SyncKey(SyncEntity.goal, goal.id)]);
    // A set's and a measurement's too: their Undo writes them back as they
    // were, and the push would otherwise send their delete after all.
    _sessions.forgetDeletes = (ids) => engine.forgetUnsentDeletes([for (final id in ids) SyncKey(SyncEntity.set, id)]);
    _body?.forgetDelete = (m) => engine.forgetUnsentDeletes([SyncKey(SyncEntity.measurement, m.id)]);
    // Goals there twice are in the duplicates offer too.
    _goals.addListener(_onRoutines);
    final network = _network;
    if (network != null) {
      unawaited(network.isOnline().then((on) => _online ??= on));
      _networkSub = network.changes.listen(_onNetwork);
    }
    _onAccount();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused || AppLifecycleState.hidden:
        if (_background) return;
        _background = true;
        _stopTimers();
        _followRemote();
        // What was logged goes up before the phone suspends the app.
        _request(SyncDirection.pushOnly);
      case AppLifecycleState.resumed:
        if (!_background) return;
        _background = false;
        _startPeriodic();
        _followRemote();
        _request(SyncDirection.both);
        // Another phone may have agreed meanwhile.
        if (_consentCheckWanted) unawaited(_checkAccountConsent());
      default:
    }
  }

  void _onNetwork(bool online) {
    final was = _online;
    _online = online;
    if (online && was == false) {
      _followRemote(again: true);
      _request(SyncDirection.both);
      if (_consentCheck == ConsentCheck.failed && _consentCheckWanted) unawaited(_checkAccountConsent());
    }
    _notify();
  }

  void _onAccount() {
    final active = account.backupEnabled;
    final uid = active ? account.user?.uid : null;
    if (uid != _activeUid) {
      _activeUid = uid;
      _choiceNeeded = false;
      _backupPhone = null;
      _movedAway = false;
      _phones = const [];
      _phonesAt = null;
      _choiceReadyFor = null;
      _bodyConsent = uid == null ? null : _bodyConsentNow;
      if (uid != null && _bodyAgreed && !_bodyConsentNow) {
        // An older agreement shared body data and the one that turned
        // backup back on doesn't: erase that body data from the cloud.
        unawaited(_setBodyPurge(uid));
      }
      if (uid != null) {
        _startPeriodic();
        _request(SyncDirection.both);
      } else {
        _stopTimers();
        _wanted = null;
      }
      _followRemote();
    } else if (uid != null) {
      final body = _bodyConsentNow;
      if (body != _bodyConsent) {
        _bodyConsent = body;
        unawaited(_bodyConsentChanged(uid, on: body));
      }
    }
    if (!account.hasConsent && _bodyPurgeFor != null) {
      // Backup was withdrawn whole: its erase takes the body data with it.
      unawaited(_setBodyPurge(null));
    }
    _bodyAgreed = account.consent?.includesBodyData ?? false;
    if (account.hasConsent || !account.isSignedIn) {
      _consentCheckedFor = null;
      _consentCheck = ConsentCheck.idle;
    } else if (_consentCheckWanted && _consentCheckedFor != account.user?.uid) {
      unawaited(_checkAccountConsent());
    }
    _notify();
  }

  // ---- the account's agreement ----------------------------------------------------

  /// Signed in, with no current agreement on this phone and nothing being
  /// erased or deleted: the account may hold one from another phone.
  bool get _consentCheckWanted =>
      _started &&
      !_disposed &&
      account.isSignedIn &&
      !account.hasConsent &&
      !account.cloudErasePending &&
      !account.deletePending &&
      !_accountLeaving;

  /// Looks the account's agreement up again ("Try again" on the account
  /// screen).
  Future<void> recheckConsent() => _consentCheckWanted ? _checkAccountConsent() : Future.value();

  /// Reads `users/{uid}.consent` and settles it with this phone's
  /// (`reconcileConsent`): an agreement given on another phone is taken (no
  /// second ask), a withdrawal made there clears an older agreement here,
  /// and a newer consent text no phone has agreed to is asked once.
  Future<void> _checkAccountConsent() {
    final uid = account.user?.uid;
    if (uid == null) return Future.value();
    return _checkingConsent ??= _readAccountConsent(uid).whenComplete(() => _checkingConsent = null);
  }

  Future<void> _readAccountConsent(String uid) async {
    _consentCheckedFor = uid;
    _consentCheck = ConsentCheck.checking;
    _notify();
    try {
      final remote = await engine.accountConsent(uid);
      if (account.user?.uid != uid || !_consentCheckWanted) {
        _consentCheck = ConsentCheck.idle;
        return;
      }
      switch (reconcileConsent(account.consent, remote)) {
        case AdoptConsent(:final consent):
          await account.adoptConsent(consent);
        case ConsentWithdrawnElsewhere(:final at):
          await account.consentWithdrawnElsewhere(at);
        case AskForConsent(:final outdated):
          if (outdated && account.consentOutdated) await _askOnce(uid);
        case KeepConsent():
          break;
      }
      _consentCheck = ConsentCheck.idle;
    } catch (e) {
      debugPrint("Sync: the account's agreement couldn't be read: $e");
      _consentCheck = ConsentCheck.failed;
    } finally {
      _notify();
    }
  }

  /// [ConsentNeededNotice], once per account and consent text.
  Future<void> _askOnce(String uid) async {
    final key = '$uid@${CloudConsent.currentVersion}';
    if (_prefs?.getString(kConsentAskedFor) == key) return;
    await _prefs?.setString(kConsentAskedFor, key);
    _notice(const ConsentNeededNotice());
  }

  bool get _bodyConsentNow => account.consent?.includesBodyData ?? false;

  Future<void> _bodyConsentChanged(String uid, {required bool on}) async {
    if (on) {
      await _setBodyPurge(null);
      try {
        await engine.enqueueBodyData();
      } catch (e) {
        debugPrint('Body data not queued: $e');
      }
      _request(SyncDirection.pushOnly);
    } else {
      await _setBodyPurge(uid);
      _request(SyncDirection.both);
    }
  }

  Future<void> _setBodyPurge(String? uid) async {
    _bodyPurgeFor = uid;
    final prefs = _prefs;
    if (prefs == null) return;
    if (uid == null) {
      await prefs.remove(kBodyPurgePending);
    } else {
      await prefs.setString(kBodyPurgePending, uid);
    }
  }

  // ---- running syncs ----------------------------------------------------------------

  /// Whether a sync may start now.
  bool get _canRun =>
      _started &&
      !_disposed &&
      _holds == 0 &&
      !_choiceNeeded &&
      account.backupEnabled &&
      !_accountLeaving;

  /// The account is signing out, deleting or withdrawing: it stops the
  /// engine itself, and nothing may bind it again meanwhile.
  bool get _accountLeaving => switch (account.busy) {
    AccountTask.signOut || AccountTask.delete || AccountTask.withdraw => true,
    _ => false,
  };

  /// "Back up now": a sync that also retries changes the server refused
  /// before their backoff ends.
  Future<void> syncNow() {
    _request(SyncDirection.both, ignoreBackoff: true);
    return _running ?? Future.value();
  }

  void _request(SyncDirection direction, {bool ignoreBackoff = false}) {
    if (!_canRun) return;
    _wanted = _wanted == null || _wanted == direction ? direction : SyncDirection.both;
    _wantIgnoreBackoff |= ignoreBackoff;
    _running ??= _drain().whenComplete(() => _running = null);
  }

  Future<void> _drain() async {
    while (_wanted != null && _canRun) {
      final direction = _wanted!;
      final ignoreBackoff = _wantIgnoreBackoff;
      _wanted = null;
      _wantIgnoreBackoff = false;
      await _runOnce(direction, ignoreBackoff);
    }
  }

  SyncAccount _syncAccount(String uid) => SyncAccount(uid: uid, consent: account.consent, liveSync: liveSync);

  Future<void> _runOnce(SyncDirection direction, bool ignoreBackoff) async {
    final uid = account.user?.uid;
    if (uid == null) return;
    _retry?.cancel();
    _syncing = true;
    _inFirstRun = _firstRunWanted;
    _firstRunWanted = false;
    _notify();
    try {
      await _purgeBodyDataIfPending(uid);
      var report = await engine.syncOnce(
        account: _syncAccount(uid),
        direction: direction,
        ignoreBackoff: ignoreBackoff,
        onProgress: _onProgress,
      );
      if (report.outcome == SyncOutcome.notAttached && _canRun && account.user?.uid == uid) {
        // A guest database (or one the account let go of): bind it, merging
        // what is here, then download the account and upload the rest.
        final attached = await engine.attach(uid);
        _boundToAccount(merged: attached.enqueued > 0);
        report = await engine.syncOnce(account: _syncAccount(uid), onProgress: _onProgress);
      }
      await _handle(report);
    } catch (e, st) {
      debugPrint('Sync controller: $e\n$st');
    } finally {
      _syncing = false;
      _inFirstRun = false;
      _progress = null;
      _notify();
    }
  }

  void _boundToAccount({required bool merged}) {
    _firstSyncPending = true;
    _attachCount++;
    _checkDuplicatesFor = merged ? account.user?.uid : null;
    if (merged) _programsHere = {for (final p in _routines.programs) p.id};
    unawaited(_keepDuplicatesCheck());
    if (_syncing) {
      _inFirstRun = true;
    } else {
      _firstRunWanted = true;
    }
    _notify();
  }

  /// Writes [_checkDuplicatesFor] and [_programsHere] for the next launch.
  Future<void> _keepDuplicatesCheck() async {
    final prefs = _prefs;
    if (prefs == null) return;
    final uid = _checkDuplicatesFor;
    try {
      if (uid == null) {
        await prefs.remove(kCheckDuplicatesFor);
        await prefs.remove(kProgramsHere);
      } else {
        await prefs.setString(kCheckDuplicatesFor, uid);
        await prefs.setStringList(kProgramsHere, [..._programsHere]);
      }
    } catch (e) {
      // This launch still checks; only a relaunch before the merge forgets.
      debugPrint('Sync: the duplicates check not kept: $e');
    }
  }

  void _onProgress(SyncProgress p) {
    _progress = p;
    _notify();
  }

  Future<void> _purgeBodyDataIfPending(String uid) async {
    if (_bodyPurgeFor != uid) return;
    try {
      await engine.purgeBodyData(uid);
      // Unless the switch went back on meanwhile (then nothing is pending).
      if (_bodyPurgeFor == uid) await _setBodyPurge(null);
    } catch (e) {
      // Offline: the next sync tries again.
      debugPrint('Body data not erased from the cloud yet: $e');
    }
  }

  Future<void> _handle(SyncReport report) async {
    _lastOutcome = report.outcome;
    _pending = report.pending;
    _rejected = report.rejected;
    final now = _now();
    switch (report.outcome) {
      case SyncOutcome.synced || SyncOutcome.budgetExhausted:
        _lastSyncedAt = now;
        _failingSince = null;
        _firstSyncPending = false;
        await _writeTime(kLastSyncedAt, now);
        await _writeTime(kFailingSince, null);
      case SyncOutcome.offline || SyncOutcome.quotaExceeded || SyncOutcome.failed:
        _failingSince ??= now;
        await _writeTime(kFailingSince, _failingSince);
      case SyncOutcome.accessDenied:
        _failingSince ??= now;
        await _writeTime(kFailingSince, _failingSince);
        await account.syncAccessDenied();
      case SyncOutcome.ownerMismatch:
        _choiceNeeded = true;
      case SyncOutcome.consentWithdrawn:
        // Turned off on another phone: off here too (sync stops with it).
        final at = report.consentWithdrawnAt;
        if (at != null && account.user?.uid != null) {
          final had = account.hasConsent;
          await account.consentWithdrawnElsewhere(at);
          if (had && !account.hasConsent) _notice(const BackupTurnedOffNotice());
        }
      case SyncOutcome.otherPhoneBacksUp:
        await _otherPhoneBacksUp(report);
      case SyncOutcome.notAttached || SyncOutcome.noConsent || SyncOutcome.cancelled:
        break;
    }
    if (report.outcome == SyncOutcome.synced) {
      _movedAway = false;
      final uid = account.user?.uid;
      if (uid != null && _backedUpFor != uid) {
        _backedUpFor = uid;
        await _prefs?.setString(kBackedUpFor, uid);
      }
    }
    _backupPhone = report.backupPhone ?? _backupPhone;
    if (report.outcome == SyncOutcome.synced || report.outcome == SyncOutcome.otherPhoneBacksUp) {
      _refreshPhonesIfStale();
    }
    final adopted = report.adoptedConsent;
    if (adopted != null) {
      // Given or changed on another phone: this phone keeps the merge. A
      // body-data switch that moved is followed by `_onAccount`.
      await account.adoptConsent(adopted);
    }
    final retry = report.retryAfter;
    if (retry != null && !_background) {
      _retry?.cancel();
      _retry = Timer(retry, () => _request(SyncDirection.both));
    }
    if (report.routinesDeletedElsewhere.isNotEmpty) {
      try {
        await _routines.keepDeletedElsewhere(report.routinesDeletedElsewhere);
      } catch (e) {
        // Gone here as everywhere; only Recently deleted misses them.
        debugPrint('Sync: routines deleted elsewhere not kept: $e');
      }
    }
    if (report.changed.isNotEmpty) await _reload(report.changed);
    _announce(report);
    if (_checkDuplicatesFor != null &&
        _checkDuplicatesFor == account.user?.uid &&
        report.outcome == SyncOutcome.synced) {
      _checkDuplicatesFor = null;
      await _keepDuplicatesCheck();
      final n = duplicateCount;
      if (n > 0) _notice(DuplicateRoutinesNotice(n));
      final programs = {
        for (final g in _programGroups(null))
          if (g.any((p) => _programsHere.contains(p.id)) && g.any((p) => !_programsHere.contains(p.id)))
            for (final p in g) p.id,
      };
      // Kept open past the snackbar, which the next one replaces for good.
      if (n > 0 || programs.isNotEmpty || _goalGroups().isNotEmpty) await _offerDuplicates(true, programs: programs);
    }
  }

  void _announce(SyncReport report) {
    for (final id in report.sessionsTakenOver) {
      _notice(WorkoutMovedNotice(id, deleted: false));
    }
    for (final id in report.openSessionsDeleted) {
      _notice(WorkoutMovedNotice(id, deleted: true));
    }
    final names = [
      for (final id in report.routinesOverwritten) ?_routines.find(id)?.name,
    ];
    if (names.isNotEmpty) _notice(RoutinesUpdatedNotice(names));
  }

  void _notice(SyncNotice n) {
    if (!_notices.isClosed) _notices.add(n);
  }

  /// Reloads the stores whose data a sync changed (money.md §3.6 pull step
  /// 8). The profile and the measurements have no store: their screens
  /// read them when they open.
  Future<void> _reload(Set<SyncEntity> changed) async {
    Future<void> quietly(String what, Future<void> Function() load) async {
      try {
        await load();
      } catch (e) {
        debugPrint('Sync: $what not reloaded: $e');
      }
    }

    await Future.wait([
      if (changed.contains(SyncEntity.exercise)) quietly('library', _library.load),
      if (changed.contains(SyncEntity.program) || changed.contains(SyncEntity.routine))
        quietly('routines', _routines.load),
      if (changed.contains(SyncEntity.session) || changed.contains(SyncEntity.set))
        quietly('history', _history.load),
      if (changed.contains(SyncEntity.goal)) quietly('goals', _goals.load),
      if (_checkins != null && changed.contains(SyncEntity.checkin)) quietly('check-ins', _checkins.load),
    ]);
  }

  /// Every store again, after this phone's data was erased under them
  /// (sign-out or deletion with "remove", "Erase this phone's data").
  Future<void> reloadAll() => _reload(SyncEntity.values.toSet());

  // ---- timers ------------------------------------------------------------------

  void _startPeriodic() {
    if (_background || !account.backupEnabled || _disposed) return;
    _periodic?.cancel();
    _periodic = Timer.periodic(foregroundEvery, (_) => _request(SyncDirection.both));
  }

  void _stopTimers() {
    _periodic?.cancel();
    _periodic = null;
    _remoteSettled?.cancel();
    _remoteSettled = null;
    _retry?.cancel();
    _retry = null;
  }

  /// Listens to the account's head while the app is in front with backup
  /// on, and stops otherwise. [again]: listen anew after a failure.
  void _followRemote({bool again = false}) {
    final uid = _started && !_disposed && !_background ? _activeUid : null;
    if (uid == _watchedUid && (_remoteSub != null || !again)) return;
    unawaited(_remoteSub?.cancel());
    _remoteSub = null;
    _watchedUid = uid;
    if (uid == null) return;
    _remoteSub = engine.remoteChanges(uid).listen(
      (_) => _remoteChanged(uid),
      onError: (Object e) {
        // Offline or refused: the periodic sync still runs, and coming back
        // (the app, the network) listens again.
        debugPrint('Sync: stopped listening to the account: $e');
        unawaited(_remoteSub?.cancel());
        _remoteSub = null;
      },
    );
  }

  void _remoteChanged(String uid) {
    // A phone the account doesn't back up has nothing to pull.
    if (uid != _watchedUid || _background || status == BackupStatus.otherPhone) return;
    _remoteSettled?.cancel();
    _remoteSettled = Timer(remoteSettle, () => _request(SyncDirection.both));
  }

  void _afterSetSaved() {
    // A phone that doesn't back up queues its sets for when it does.
    if (!account.backupEnabled || status == BackupStatus.otherPhone) return;
    _afterSet?.cancel();
    _afterSet = Timer(afterSetDelay, () => _request(SyncDirection.pushOnly));
  }

  void _afterFinish() {
    _afterSet?.cancel();
    _request(SyncDirection.both);
  }

  // ---- pausing -------------------------------------------------------------------

  /// Runs [body] ("Erase all data", a restore or merge from a file) with
  /// sync stopped: the run under way is cancelled at its next step and
  /// waited for, nothing starts meanwhile, and a sync runs once it is done.
  Future<void> pausedWhile(Future<void> Function() body) async {
    _holds++;
    _stopTimers();
    _afterSet?.cancel();
    _notify();
    try {
      await engine.stopRunning();
      await _running;
      await body();
    } finally {
      _holds--;
      if (_holds == 0) {
        _startPeriodic();
        _request(SyncDirection.both);
      }
      _notify();
    }
  }

  // ---- sign-out, the other account, duplicates ------------------------------------------

  /// What sign-out may offer: "Remove workouts from this phone" only when
  /// everything here is in the account (money.md §3.8).
  Future<RemovalCheck> checkRemoval() async {
    final uid = account.user?.uid;
    var attached = false;
    var pending = 0;
    var bodyOnly = false;
    try {
      // Bound to this account: everything here was queued at the bind, and
      // every change since by the triggers, so an empty queue means it is
      // all in the account.
      attached = uid != null &&
          account.backupEnabled &&
          !_choiceNeeded &&
          await engine.boundAccount() == uid;
      pending = await engine.pendingCount();
      final bodyConsent = account.consent?.includesBodyData ?? false;
      if (!bodyConsent) bodyOnly = await (_bodyDataOnPhone?.call() ?? Future.value(false));
    } catch (e) {
      debugPrint('Sync: removal check failed: $e');
      return const RemovalCheck(attached: false, pending: 0, bodyDataNotBackedUp: false);
    }
    return RemovalCheck(attached: attached, pending: pending, bodyDataNotBackedUp: bodyOnly);
  }

  /// The merge-or-erase choice for a phone whose data belongs to another
  /// account (money.md §3.8): merge it into the signed-in account, or erase
  /// it and download the account. Close a workout kept in memory before
  /// erasing.
  Future<void> resolveOwnerMismatch({required bool eraseThisPhone}) async {
    final uid = account.user?.uid;
    if (uid == null || !account.backupEnabled) return;
    final result = await engine.attach(
      uid,
      mode: eraseThisPhone ? AttachMode.replaceLocal : AttachMode.merge,
    );
    _choiceNeeded = false;
    _lastOutcome = null;
    _boundToAccount(merged: !eraseThisPhone && result.enqueued > 0);
    if (result.erased) await reloadAll();
    _request(SyncDirection.both);
  }

  /// Whether the offer to remove what the last merge left there twice is
  /// open ([kDuplicatesOffered]): the Routines tab and the account screen
  /// show it, counted afresh ([duplicateCount], [duplicatePrograms]), so a
  /// copy deleted by hand or a later sync never leaves a wrong number. Only
  /// after a merge: two identical routines filed in different folders on
  /// purpose are never offered otherwise.
  bool get offersDuplicates => _duplicatesOffered;

  /// The routines [removeDuplicateRoutines] would remove.
  int get duplicateCount => duplicateRoutines().fold<int>(0, (sum, group) => sum + group.length - 1);

  /// Keeps both copies: the offer closes.
  Future<void> dismissDuplicates() => _offerDuplicates(false);

  Future<void> _offerDuplicates(bool on, {Set<String> programs = const {}}) async {
    if (_duplicatesOffered == on) return;
    _duplicatesOffered = on;
    _duplicateProgramIds = on ? programs : const {};
    _notify();
    final prefs = _prefs;
    if (prefs == null) return;
    if (on) {
      await prefs.setBool(kDuplicatesOffered, true);
      await prefs.setStringList(kDuplicatePrograms, programs.toList());
    } else {
      await prefs.remove(kDuplicatesOffered);
      await prefs.remove(kDuplicatePrograms);
    }
  }

  /// While the offer is open, the routines (or goals) changing may end it:
  /// the copies deleted by hand, edited apart, or removed on another phone.
  void _onRoutines() {
    if (!_duplicatesOffered || !_routines.loaded) return;
    if (duplicateCount == 0 && duplicatePrograms().isEmpty && duplicateGoals().isEmpty) {
      unawaited(_offerDuplicates(false));
    } else {
      _notify();
    }
  }

  /// Routines that are there more than once with the same name and
  /// exercises (in the same program day, if any; the lifter's own, filed
  /// in a program that never ran, in the same program at any day): each
  /// group oldest first, the one kept. A starter program installed on two
  /// phones (two ids, one template) is [duplicatePrograms]'.
  List<List<Routine>> duplicateRoutines() {
    final groups = <String, List<Routine>>{};
    final own = _routines.ownProgramIds;
    for (final r in _routines.routines) {
      final key = [
        r.name,
        r.programId,
        if (!own.contains(r.programId)) r.programDay,
        for (final i in _routines.itemsFor(r.id)) _itemKey(i),
      ].join('\u0000');
      groups.putIfAbsent(key, () => []).add(r);
    }
    return [
      for (final g in groups.values)
        if (g.length > 1)
          g..sort((a, b) {
            final byAge = a.createdAt.compareTo(b.createdAt);
            return byAge != 0 ? byAge : a.id.compareTo(b.id);
          }),
    ];
  }

  static String _itemKey(RoutineExercise i) {
    final m = i.toMap()..remove('id')..remove('routine_id');
    final keys = m.keys.toList()..sort();
    return [for (final k in keys) '$k=${m[k]}'].join(',');
  }

  /// Starter programs there twice, as installing one on both phones leaves
  /// them (onboarding, then joining the account): the same template, not
  /// one the lifter made, with the same days. Each install draws its own
  /// program id, so their days never match as [duplicateRoutines]; and a
  /// trained copy's targets have moved on, so the days match by name and
  /// place, not exercises. Only those the offer was made for: one copy from
  /// this phone, one from the account. Each group: the one kept first, the
  /// copy with the most finished workouts (the lifter's real plan), else
  /// the oldest.
  List<List<Program>> duplicatePrograms() => _duplicatesOffered ? _programGroups(_duplicateProgramIds) : const [];

  /// [duplicatePrograms] among [among] (null: every program).
  List<List<Program>> _programGroups(Set<String>? among) {
    final groups = <String, List<Program>>{};
    for (final p in _routines.programs) {
      if (p.isCustom || (among != null && !among.contains(p.id))) continue;
      final days = _routines.routinesIn(p.id);
      if (days.isEmpty) continue;
      final key = [p.templateId, for (final d in days) '${d.programDay}:${d.name}'].join('\u0000');
      groups.putIfAbsent(key, () => []).add(p);
    }
    int done(Program p) {
      final days = {for (final d in _routines.routinesIn(p.id)) d.id};
      return _history.sessions.where((s) => days.contains(s.routineId)).length;
    }

    return [
      for (final g in groups.values)
        if (g.length > 1)
          g..sort((a, b) {
            final byDone = done(b).compareTo(done(a));
            if (byDone != 0) return byDone;
            final byAge = a.startedAt.compareTo(b.startedAt);
            return byAge != 0 ? byAge : a.id.compareTo(b.id);
          }),
    ];
  }

  /// Removes the copies [duplicateRoutines] and [duplicatePrograms] found,
  /// keeping the first of each; their workouts move to the one kept (a
  /// program's, day by day). A program copy that was running hands that to
  /// the one kept: the merge's load ended every program but the newest,
  /// which is usually the fresh copy. The offer closes. Returns how many
  /// routines went, and what [restoreDuplicates] puts back (Undo; the
  /// workouts stay with the one kept). Nothing is sent yet: a restored row
  /// keeps its old version, which loses to a deletion already in the
  /// account, so the caller syncs once Undo has gone ([removeDuplicatesWithUndo]).
  /// The copies of [duplicateGoals] go too ([goals], for Undo).
  Future<({int count, List<RemovedRoutines> undo, List<Goal> goals})> removeDuplicateRoutines() async {
    var removed = 0;
    final undo = <RemovedRoutines>[];
    final programs = duplicatePrograms();
    final goals = [for (final group in duplicateGoals()) ...group.skip(1)];
    for (final g in goals) {
      await _goals.delete(g.id);
    }
    for (final group in duplicateRoutines()) {
      final keep = group.first;
      for (final dup in group.skip(1)) {
        await _sessions.relinkRoutine(dup.id, keep.id);
        undo.add(await _routines.delete(dup.id));
        removed++;
      }
    }
    for (final group in programs) {
      final keep = group.first;
      final keepDays = {for (final d in _routines.routinesIn(keep.id)) d.programDay: d.id};
      for (final dup in group.skip(1)) {
        for (final day in _routines.routinesIn(dup.id)) {
          final to = keepDays[day.programDay];
          if (to != null) await _sessions.relinkRoutine(day.id, to);
          removed++;
        }
        undo.add(await _routines.deleteProgram(dup.id, withRoutines: true));
        if (dup.isActive) await _routines.resumeProgram(keep.id);
      }
    }
    await _offerDuplicates(false);
    if (removed > 0) await _history.load();
    return (count: removed, undo: undo, goals: goals);
  }

  /// Undo for [removeDuplicateRoutines]: the copies come back, a program
  /// copy running again as it was, and the [goals] it removed.
  Future<void> restoreDuplicates(List<RemovedRoutines> removed, {List<Goal> goals = const []}) async {
    for (final r in removed.reversed) {
      await _routines.restore(r);
    }
    for (final g in goals) {
      await _goals.restore(g);
    }
    await _history.load();
  }

  /// Goals there more than once, the same kind and target (and lift, for a
  /// 1RM goal), while the offer is open: onboarding on a new phone adds a
  /// weekly goal the account has already (F146). Each group in the goals'
  /// order, the one kept first (Home's week bar counts towards the first).
  List<List<Goal>> duplicateGoals() => _duplicatesOffered ? _goalGroups() : const [];

  List<List<Goal>> _goalGroups() {
    final groups = <String, List<Goal>>{};
    for (final g in _goals.goals) {
      groups.putIfAbsent('${g.type.name}\u0000${g.targetExerciseId}\u0000${g.targetValue}', () => []).add(g);
    }
    return [for (final g in groups.values) if (g.length > 1) g];
  }

  /// The goals [removeDuplicateRoutines] would remove.
  int get duplicateGoalCount => duplicateGoals().fold<int>(0, (sum, group) => sum + group.length - 1);

  // ---- one backed-up phone (backup_phone.dart) -------------------------------------

  bool Function()? _liveSyncPolicy;
  Future<void> Function()? _refreshLiveSync;
  bool? _liveSyncSeen;

  /// The account's backed-up phone as the last sync read it; null before.
  BackupPhone? _backupPhone;

  /// The last sync stopped on a phone that had been the backed-up one.
  bool _movedAway = false;

  /// The account whose "is this phone really free?" check (Pro's latest
  /// answer) is done, so its choice may be asked.
  String? _choiceReadyFor;
  String? _askedFor;
  String? _movedSeen;
  late String? _backedUpFor = _prefs?.getString(kBackedUpFor);

  List<AccountPhone> _phones = const [];
  DateTime? _phonesAt;

  /// Every phone of the account syncs: Pro, or anyone before Pro is on sale
  /// (`ProController.earlyAccessUsable`, wired by `linkSyncToPro`). Off,
  /// only the backed-up phone does. On without a policy, as before Pro.
  bool get liveSync => _liveSyncPolicy?.call() ?? true;

  /// Follows [allowed] for [liveSync]; [refresh] asks for its latest answer
  /// before a phone is asked to become the backed-up one, so a subscriber's
  /// new phone, whose Pro hasn't arrived yet, isn't asked. Call
  /// [liveSyncChanged] when [allowed] may have changed.
  void setLiveSync(bool Function()? allowed, {Future<void> Function()? refresh}) {
    _liveSyncPolicy = allowed;
    _refreshLiveSync = refresh;
    _liveSyncSeen = liveSync;
  }

  /// Live sync turned on (Pro bought: this phone syncs too) or off (Pro
  /// ended, or went on sale: only the backed-up phone goes on): syncs now.
  void liveSyncChanged() {
    final now = liveSync;
    if (_liveSyncSeen == now) return;
    _liveSyncSeen = now;
    _request(SyncDirection.both);
    _notify();
  }

  /// The phone the account backs up, as the last sync read it (this phone
  /// once it is that one); null before a sync read it.
  BackupPhone? get backupPhone => _backupPhone;

  /// Whether this phone is the account's backed-up phone.
  bool get backsUpHere {
    final id = installId;
    return id != null && _backupPhone?.deviceId == id;
  }

  /// [BackupStatus.otherPhone] on a phone that was the backed-up one: the
  /// backup moved away from it (rather than a new phone, which is asked).
  bool get backupMovedAway => status == BackupStatus.otherPhone && _movedAway;

  /// The question for a phone that never synced with the account, asked
  /// once (Back up & sync opens it): make this the backed-up phone? Not
  /// until Pro's latest answer is in ([setLiveSync]'s `refresh`).
  bool get backupChoiceDue {
    final uid = account.user?.uid;
    return uid != null &&
        status == BackupStatus.otherPhone &&
        !_movedAway &&
        _choiceReadyFor == uid &&
        (_askedFor ?? _prefs?.getString(kBackupAskedFor)) != uid;
  }

  /// The question was put ([backupChoiceDue]); "Back up this phone" stays
  /// in Back up & sync.
  Future<void> markBackupChoiceAsked() async {
    final uid = account.user?.uid;
    if (uid == null) return;
    _askedFor = uid;
    _notify();
    await _prefs?.setString(kBackupAskedFor, uid);
  }

  /// "Back up this phone": the account backs up this phone from now on, and
  /// a sync restores the account here (download) and uploads what waited
  /// on this phone; the other phone stops at its next sync. Nothing is
  /// deleted. False when the account couldn't be reached (nothing changed).
  Future<bool> backUpThisPhone() async {
    final uid = account.user?.uid;
    if (uid == null || !account.backupEnabled) return false;
    try {
      await engine.claimBackup(uid);
    } on SyncRemoteException catch (e) {
      debugPrint('Sync: this phone could not take the backup: $e');
      return false;
    }
    if (account.user?.uid != uid) return false;
    _askedFor = uid;
    await _prefs?.setString(kBackupAskedFor, uid);
    _lastOutcome = null;
    _movedAway = false;
    final id = installId;
    // This phone's name comes with the next sync's report.
    if (id != null) _backupPhone = BackupPhone(deviceId: id);
    // The restore is this phone's first sync with the account, with its sheet.
    _firstSyncPending = true;
    _attachCount++;
    _firstRunWanted = true;
    _notify();
    _request(SyncDirection.both);
    return true;
  }

  /// The account's phones seen in the last 30 days, the most recent first
  /// (the registry: `users/{uid}/devices`); empty until read.
  List<AccountPhone> get phones {
    final now = _now();
    return [
      for (final p in _phones)
        if (p.seenSince(now)) p,
    ]..sort((a, b) => b.lastSeen!.compareTo(a.lastSeen!));
  }

  /// How many phones sync live (at least this one).
  int get liveSyncPhones => math.max(1, phones.length);

  /// Reads the registry again (after a sync, at most hourly; Back up & sync
  /// after a claim). A failure keeps what was read before.
  Future<void> refreshPhones() async {
    final uid = account.user?.uid;
    if (uid == null) return;
    try {
      final phones = await engine.accountPhones(uid);
      if (account.user?.uid != uid) return;
      _phones = phones;
      _phonesAt = _now();
      _notify();
    } catch (e) {
      debugPrint("Sync: the account's phones couldn't be read: $e");
    }
  }

  void _refreshPhonesIfStale() {
    final at = _phonesAt;
    if (at != null && _now().difference(at) < const Duration(hours: 1)) return;
    _phonesAt = _now();
    unawaited(refreshPhones());
  }

  Future<void> _otherPhoneBacksUp(SyncReport report) async {
    final uid = account.user?.uid;
    final to = report.backupPhone;
    if (uid == null || to == null) return;
    _movedAway = report.backedUpHereBefore || _backedUpFor == uid;
    if (_movedAway) {
      final key = '$uid|${to.deviceId}|${to.movedAtMs}';
      if ((_movedSeen ?? _prefs?.getString(kBackupMovedSeen)) == key) return;
      unawaited(_tellMoved(uid, to, key));
    } else if (_choiceReadyFor != uid) {
      unawaited(_confirmFree(uid));
    }
  }

  /// Pro's latest answer before "Backup moved" too ([BackupMovedNotice],
  /// once per move [key]): a lifter who just bought live sync on the other
  /// phone, or signed in again before Pro came back, syncs live instead.
  Future<void> _tellMoved(String uid, BackupPhone to, String key) async {
    try {
      await _refreshLiveSync?.call().timeout(const Duration(seconds: 10));
    } catch (e) {
      debugPrint('Sync: Pro not refreshed before saying the backup moved: $e');
    }
    if (_disposed || account.user?.uid != uid) return;
    if (liveSync) {
      liveSyncChanged();
      return;
    }
    // Told meanwhile, by a run that stopped too.
    if ((_movedSeen ?? _prefs?.getString(kBackupMovedSeen)) == key) return;
    _movedSeen = key;
    await _prefs?.setString(kBackupMovedSeen, key);
    _notice(BackupMovedNotice(to));
  }

  /// Pro's latest answer before the question: a subscriber's new phone
  /// gets its Pro from the store a moment after signing in.
  Future<void> _confirmFree(String uid) async {
    try {
      await _refreshLiveSync?.call().timeout(const Duration(seconds: 10));
    } catch (e) {
      debugPrint('Sync: Pro not refreshed before asking: $e');
    }
    if (_disposed || account.user?.uid != uid) return;
    _choiceReadyFor = uid;
    liveSyncChanged();
    _notify();
  }

  // ---- helpers --------------------------------------------------------------------

  DateTime? _readTime(String key) {
    final ms = _prefs?.get(key);
    return ms is int ? DateTime.fromMillisecondsSinceEpoch(ms) : null;
  }

  Future<void> _writeTime(String key, DateTime? at) async {
    final prefs = _prefs;
    if (prefs == null) return;
    if (at == null) {
      await prefs.remove(key);
    } else {
      await prefs.setInt(key, at.millisecondsSinceEpoch);
    }
  }

  void _notify() {
    if (_disposed) return;
    _followAttention();
    notifyListeners();
  }

  /// Keeps [pausedSince] with [needsAttention]: set the first time it holds,
  /// cleared once it doesn't (signed in again, merged or erased, agreed,
  /// signed out). Left alone while that isn't known yet: the account
  /// starting, its agreement being looked up, or this launch's first sync
  /// not back yet to say whether the phone holds another account's data.
  void _followAttention() {
    if (!_started) return;
    if (needsAttention) {
      final since = _pausedSince;
      if (since == null) {
        _pausedSince = _now();
        unawaited(_writeTime(kPausedSince, _pausedSince));
      }
      final left = troubleAfter - _now().difference(_pausedSince!);
      if (left > Duration.zero && !(_pausedTimer?.isActive ?? false)) _pausedTimer = Timer(left, _notify);
      return;
    }
    final unknown = account.status == AccountStatus.starting ||
        account.status == AccountStatus.unavailable ||
        (account.isSignedIn && account.consentOutdated) ||
        (account.backupEnabled && _lastOutcome == null);
    if (unknown || _pausedSince == null) return;
    _pausedSince = null;
    _pausedTimer?.cancel();
    _pausedTimer = null;
    unawaited(_writeTime(kPausedSince, null));
  }

  @override
  void dispose() {
    _disposed = true;
    if (_started) {
      WidgetsBinding.instance.removeObserver(this);
      account.removeListener(_onAccount);
      _routines.removeListener(_onRoutines);
      _routines.forgetDeletes = null;
      _goals.forgetDelete = null;
      _sessions.forgetDeletes = null;
      _body?.forgetDelete = null;
      _goals.removeListener(_onRoutines);
    }
    _stopTimers();
    _pausedTimer?.cancel();
    _afterSet?.cancel();
    _networkSub?.cancel();
    _remoteSub?.cancel();
    _notices.close();
    super.dispose();
  }
}

/// [WorkoutHooks] for sync: the writer of a workout, the set numbers on
/// Finish, and the pushes that follow a set and a finish.
class SyncWorkoutHooks implements WorkoutHooks {
  SyncWorkoutHooks(this._sync, this._sessions);

  final SyncController _sync;
  final SessionRepository _sessions;

  String? get _installId => _sync.installId;

  @override
  Future<void> started(String sessionId) async {
    final id = _installId;
    if (id == null) return;
    try {
      await _sessions.setWriter(sessionId, id);
    } catch (e) {
      // Without it the workout still counts as this phone's (no writer).
      debugPrint('Workout writer not saved: $e');
    }
  }

  @override
  void setSaved(String sessionId) => _sync._afterSetSaved();

  @override
  Future<void> finished(String sessionId) async {
    try {
      final sets = await _sessions.getSetsForSession(sessionId);
      final numbers = finishNumbers([
        for (final s in sets)
          NumberedSet(
            id: s.id,
            exerciseId: s.exerciseId,
            occurrence: s.occurrence,
            setNumber: s.setNumber,
            loggedAt: s.loggedAt?.millisecondsSinceEpoch,
            side: s.side,
          ),
      ]);
      await _sessions.setNumbers(numbers);
    } catch (e) {
      // The numbers stay as they are, which only shows in History.
      debugPrint('Sets not renumbered on finish: $e');
    }
    _sync._afterFinish();
  }

  @override
  bool isWrittenHere(WorkoutSession session) {
    final id = _installId;
    return id == null || SyncSchema.isWrittenHere(session.deviceId, id);
  }

  @override
  Future<void> continueHere(String sessionId) async {
    final id = _installId;
    if (id == null) return;
    await _sessions.setWriter(sessionId, id);
    _sync._request(SyncDirection.pushOnly);
  }
}
