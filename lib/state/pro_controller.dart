import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/pricing.dart';
import '../config/pro_features.dart';
import '../services/billing/billing.dart';
import '../services/billing/billing_config.dart';
import '../services/billing/entitlement_cache.dart';
import '../services/billing/entitlements.dart';
import '../services/billing/fake_billing.dart';
import '../services/billing/revenuecat_billing.dart';
import '../services/billing/trial_reminder.dart';
import '../services/crash_reports.dart';
import '../services/pro_offers.dart';
import '../services/upsell_policy.dart';

enum OffersState { idle, loading, ready, failed }

/// What the controller is doing (one thing at a time).
enum ProTask { purchase, restore }

/// Something to tell the user once (a snackbar or dialog).
enum ProNotice {
  purchased,

  /// Bought lifetime while a subscription still renews: the stores don't
  /// cancel it, so the user must (money.md §1.4).
  cancelOldSubscription,
  restored,
  nothingToRestore,

  /// "Already owned" while buying, and the restore that followed found
  /// nothing yet: said calmly, not as an error.
  ownedElsewhere,

  /// "Already owned" while a guest buys: nothing restored yet. The store
  /// account's Pro may be an aGAIN account's, and a restore moves it to this
  /// guest (money.md §2.5, store-setup.md 4.2), so the screen asks first, as
  /// its Restore purchases does.
  ownedAsGuest,

  /// Paid with a method that confirms later.
  pending,
}

/// Pro on this phone: the store's answer and the offline cache, merged by
/// [Entitlements]. Widgets read [isPro]; `ProGate` and the
/// Pro screen are the only places that act on it.
///
/// Offline-first like the rest of the app: the cached entitlement is read
/// synchronously when this is built, so Pro shows from the first frame,
/// and [start] (store setup and a refresh) runs after the first frame
/// without blocking anything. Store errors are kept for the screen and
/// never change [isPro].
class ProController extends ChangeNotifier {
  ProController({
    required Billing billing,
    required EntitlementCache cache,
    required this.upsell,
    DateTime Function()? clock,
    bool? featuresReady,
    TrialReminder? trialReminder,
    void Function(BillingProblem problem)? reportProblem,
    bool? releaseBuild,
    Timer Function(Duration wait, void Function() then)? timer,
  }) : _billing = billing,
       _cache = cache,
       _now = clock ?? DateTime.now,
       _reminder = trialReminder,
       _report = reportProblem ?? CrashReports.recordNonFatal,
       _release = releaseBuild ?? kReleaseMode,
       _timer = timer,
       featuresReady = featuresReady ?? ProFeature.anyAvailable,
       _ent = cache.read() {
    proOffers = ProOffers(upsell.prefs, upsell, clock: _now);
    _scheduleChange();
  }

  /// The app's controller: RevenueCat when a key was passed at build time
  /// (`REVENUECAT_ANDROID_KEY` / `REVENUECAT_IOS_KEY`), otherwise the test
  /// store, which sells nothing in release builds. With the trial reminder.
  factory ProController.create({required SharedPreferences prefs}) {
    final key = kIsWeb ? null : BillingConfig.apiKeyFor(defaultTargetPlatform);
    return ProController(
      billing: key != null
          ? RevenueCatBilling(apiKey: key)
          : FakeBilling(prefs: prefs, purchasesEnabled: !kReleaseMode),
      cache: EntitlementCache(prefs),
      upsell: UpsellPolicy(prefs),
      trialReminder: kIsWeb ? null : TrialReminder(PluginTrialReminderNotifications(), prefs: prefs),
      timer: Timer.new,
    );
  }

  final Billing _billing;
  final EntitlementCache _cache;
  final DateTime Function() _now;
  final UpsellPolicy upsell;

  /// The caps on the moments the app offers Pro by itself.
  late final ProOffers proOffers;

  /// The moment that opened the Pro screen last ([loadOffers]), tagged on
  /// the store customer before a purchase.
  ProEntry? _entry;
  ProEntry? get entry => _entry;

  /// The notification two days before a store trial charges; it follows
  /// every store answer ([_set]) and the cached one at [start].
  final TrialReminder? _reminder;

  /// A billing step that failed, as a non-fatal crash report by its code
  /// (no behaviour analytics): configure, identify, the identity check,
  /// offers, purchases and restores. Offline (`network`) is left out where
  /// it is everyday: starting, signing in, loading the plans.
  final void Function(BillingProblem problem) _report;

  /// A release build: sales open only with the founders date set (audit
  /// E6, owner's pick 17 Oct), so one build-time date opens both stores and
  /// no lifetime is sold outside its dated window. Debug runs (sandbox
  /// purchases with a key) don't need it.
  final bool _release;

  /// Makes the one-shot timer of [_scheduleChange]; none in tests that
  /// don't pass one (a widget test fails on a timer still pending).
  final Timer Function(Duration wait, void Function() then)? _timer;
  Timer? _changeTimer;

  /// The longest wait between looks: a year's timer is fine on a phone, and
  /// this keeps it short where timers aren't (a browser's 24.8 days).
  static const _longestWait = Duration(days: 20);

  /// Whether any Pro feature works in this build. Real purchases stay
  /// closed until one does: selling features that don't exist yet would not
  /// be honest.
  final bool featuresReady;

  Entitlements _ent;
  String? _uid;

  /// Whether [setUser] has been called yet: until then a null [_uid] means
  /// "not known yet", not "signed out".
  var _userKnown = false;

  Future<void>? _started;
  Future<bool>? _configuring;
  var _billingReady = false;
  BillingErrorCode? _billingFailure;
  StreamSubscription<StoreEntitlement>? _sub;
  var _disposed = false;

  OffersState _offersState = OffersState.idle;
  List<PlanOffer> _offers = const [];
  BillingErrorCode? _offersError;

  ProTask? _busy;
  BillingErrorCode? _error;
  ProPlan? _errorPlan;
  ProNotice? _notice;

  // ---- state ------------------------------------------------------------------------

  Entitlements get entitlements => _ent;

  /// The controller's clock (tests use a fake one).
  DateTime get now => _now();
  bool get isPro => _ent.isProAt(_now());
  ProSource get source => _ent.sourceAt(_now());

  /// The store's last answer (active or not), if any.
  StoreEntitlement? get store => _ent.store;

  /// Pro from a purchase (every Pro is one now).
  bool get hasPurchase => _ent.storeProAt(_now());

  bool get billingIssue => hasPurchase && (store?.billingIssue ?? false);

  /// In the store's free trial: nothing paid yet ([StoreEntitlement.trial]).
  bool get inTrial => hasPurchase && (store?.trial ?? false);

  bool get isTestStore => _billing.isTestStore;

  /// The test store simulating purchases (debug and profile builds only).
  bool get simulatesSales => _billing.simulatesSales;

  /// Purchases are open: in a test store that simulates sales (for QA),
  /// and otherwise once a Pro feature ships and a real store sells it,
  /// and in a release build once `FOUNDERS_OPENS` is set. A release build
  /// without a store key keeps them closed.
  bool get salesOpen =>
      _billing.simulatesSales ||
      (featuresReady && !_billing.isTestStore && (!_release || Founders.opensAt != null));

  /// What this release build lacks to sell Pro on this phone, by define:
  /// the platform's store key, `FOUNDERS_OPENS` (or one that doesn't parse).
  /// Empty in debug and profile builds and in a `PRO_SALES=off` build. The
  /// build check (`BillingConfig.releaseSetupChecked`) stops a release build
  /// with neither; this is the rest, said on the Pro screen and recorded at
  /// [start], so it can't ship unnoticed either.
  List<String> get missingSetup => !_release || BillingConfig.salesOff
      ? const []
      : [
          if (_billing.isTestStore) BillingConfig.keyNameFor(defaultTargetPlatform),
          if (Founders.opensAt == null) 'FOUNDERS_OPENS',
        ];

  /// Whether the Pro features that launched free ([EarlyAccess]: advanced
  /// programs, measurements beyond weight and waist, progress photos) can be
  /// used to make something new: free until sales open, then with Pro. What
  /// the lifter already made with them stays theirs either way.
  bool get earlyAccessUsable => !salesOpen || isPro;

  /// Whether charts reach past the free window ([FreeCharts.months]) to a
  /// year and all time: free until sales open, then with Pro. Records and
  /// the history itself are never windowed.
  bool get allTimeCharts => !salesOpen || isPro;

  /// Whether Pro's looks (`AppPalettes.isPro`, `BackdropStyle.isPro`) can
  /// be worn: until sales open (when only those that launched free,
  /// [EarlyAccess], are offered), then with Pro.
  bool get proLooksUsable => !salesOpen || isPro;

  /// Whether Plan with AI's Connect an app ([ProFeature.aiConnect]) can
  /// connect a new AI app: until sales open, then with Pro. The server
  /// checks it too, and keeps an app connected before sales opened working.
  /// Copy & paste is always free.
  bool get aiConnectUsable => !salesOpen || isPro;

  String? get userId => _uid;

  OffersState get offersState => _offersState;
  List<PlanOffer> get offers => _offers;

  /// Why [offers] failed: [BillingErrorCode.network] means "connect to see
  /// prices"; never a cached price.
  BillingErrorCode? get offersError => _offersError;

  PlanOffer? offerFor(ProPlan plan) => _offers.where((o) => o.plan == plan).firstOrNull;

  ProTask? get busy => _busy;
  bool get isBusy => _busy != null;

  /// The last action's failure, as a typed code (the screen words it).
  BillingErrorCode? get error => _error;

  /// The plan a failed purchase was for ([error]).
  ProPlan? get errorPlan => _errorPlan;
  ProNotice? get notice => _notice;

  // ---- lifecycle ----------------------------------------------------------------------

  /// Counts the launch, sets up the store and asks it for the latest
  /// answer. Call once after the first frame; safe to call again.
  Future<void> start() => _started ??= _start();

  Future<void> _start() async {
    await upsell.recordLaunch();
    final missing = missingSetup;
    if (missing.isNotEmpty) {
      _report(BillingProblem('setup without ${missing.join(', ')}', BillingErrorCode.notConfigured));
    }
    // Set right from the cache too: a phone restarted, or offline now.
    unawaited(_reminder?.follow(_ent.store));
    if (!await _ensureBilling()) return;
    await refresh();
    await _followSwitch();
  }

  /// The store's word on which Pro offers are off; kept when it can't say.
  Future<void> _followSwitch() async {
    final off = await _billing.offersOff();
    if (off != null) await proOffers.setRemoteOff(off);
  }

  Future<bool> _ensureBilling() => _configuring ??= _configure();

  Future<bool> _configure() async {
    final uid = _uid;
    try {
      await _billing.configure(appUserId: uid);
    } on BillingFailure catch (f) {
      debugPrint('Billing unavailable: $f');
      _report(BillingProblem('configure', f.code));
      _billingFailure = f.code;
      _configuring = null; // a later call may try again
      _notify();
      return false;
    }
    _billingReady = true;
    _billingFailure = null;
    await _sub?.cancel();
    _sub = _billing.changes.listen(_applyAnswer);
    // Signed in or out while the store was starting. Signed out, too: a
    // start without a user keeps the SDK's last customer, which may be an
    // account this phone has since let go of.
    if (_uid != uid || (_userKnown && _uid == null)) await _identify(_uid);
    return true;
  }

  /// Asks the store again. A failure changes nothing: a network error never
  /// downgrades.
  Future<void> refresh() async {
    if (!_billingReady) return;
    try {
      await _applyAnswer(await _billing.refresh());
    } on BillingFailure catch (f) {
      debugPrint('Pro refresh failed, keeping the cached entitlement: $f');
    }
  }

  /// Follows the account: a sign-in ([uid]) or sign-out (null). Called by
  /// whoever owns the `AccountController`.
  ///
  /// The first call goes to the store even when it is a guest's null: the
  /// SDK keeps its last customer across launches, so after "use the phone as
  /// a guest" (a lost sign-in let go of) or a sign-out whose `logOut` failed,
  /// it would otherwise stay that account and keep its subscription here.
  Future<void> setUser(String? uid) async {
    if (_userKnown && uid == _uid) return;
    // A guest's first word after an account this launch never heard of (a
    // lost sign-in let go of) is that account's sign-out too: its `logOut`
    // may fail offline, and the cache is still the account's.
    final signingOut = uid == null && (_uid != null || (!_userKnown && _cache.readUser() != null));
    _userKnown = true;
    _uid = uid;
    if (signingOut) {
      // A subscription belongs to the account; a lifetime purchase stays
      // with this phone's store account.
      await _set(_ent.signedOut());
    }
    await _cache.writeUser(uid);
    if (!_billingReady) return;
    await _identify(uid);
  }

  Future<void> _identify(String? uid) async {
    try {
      await _applyAnswer(await _billing.identify(uid));
    } on BillingFailure catch (f) {
      debugPrint('Billing identify failed: $f');
      if (f.code != BillingErrorCode.network) _report(BillingProblem('identify', f.code));
    }
  }

  Future<void> _applyAnswer(StoreEntitlement answer) => _set(_ent.withStoreAnswer(answer));

  Future<void> _set(Entitlements next) async {
    if (next == _ent) return;
    _ent = next;
    _scheduleChange();
    _notify();
    unawaited(_reminder?.follow(next.store));
    await _cache.write(next);
  }

  // ---- offers and purchases -------------------------------------------------------------

  /// [from] is the moment that opened the Pro screen: its RevenueCat
  /// placement, and the `pro_source` a purchase is tagged with.
  Future<void> loadOffers({ProEntry? from}) async {
    if (from != null) _entry = from;
    if (_offersState == OffersState.loading) return;
    _offersState = OffersState.loading;
    _offersError = null;
    _notify();
    if (!await _ensureBilling()) {
      _offersState = OffersState.failed;
      _offersError = _billingFailure ?? BillingErrorCode.storeUnavailable;
      _notify();
      return;
    }
    try {
      _offers = await _billing.offerings(placement: _entry?.id);
      _offersState = OffersState.ready;
    } on BillingFailure catch (f) {
      _offers = const [];
      _offersState = OffersState.failed;
      _offersError = f.code;
      if (f.code != BillingErrorCode.network) _report(BillingProblem('offers', f.code));
    }
    _notify();
  }

  /// Buys [offer]. True once the store confirmed the purchase.
  Future<bool> buy(PlanOffer offer) async {
    if (_busy != null || !salesOpen || !_billingReady) return false;
    final hadRenewing = hasPurchase && (store?.stillBilling ?? false);
    _begin(ProTask.purchase);
    try {
      if (!await _identified()) return false;
      await _billing.tagSource((_entry ?? ProEntry.badge).id);
      final outcome = await _billing.purchase(offer);
      switch (outcome.status) {
        case PurchaseStatus.cancelled:
          return false;
        case PurchaseStatus.pending:
          _notice = ProNotice.pending;
          return false;
        case PurchaseStatus.purchased:
          final answer = outcome.entitlement;
          if (answer != null) await _applyAnswer(answer);
          _notice = offer.plan == ProPlan.lifetime && hadRenewing
              ? ProNotice.cancelOldSubscription
              : ProNotice.purchased;
          return true;
      }
    } on BillingFailure catch (f) {
      debugPrint('Purchase failed: $f');
      _report(BillingProblem('purchase', f.code));
      if (f.code == BillingErrorCode.alreadyOwned) {
        // A guest is never restored without asking (money.md §2.5).
        if (_userKnown && _uid == null) {
          _notice = ProNotice.ownedAsGuest;
          return false;
        }
        return await _restoreOwned();
      }
      _error = f.code;
      _errorPlan = offer.plan;
      return false;
    } finally {
      _end();
    }
  }

  /// "Already owned" while buying: App Review's sandbox account bought it in
  /// an earlier build, and the red error it got Masareefy rejected (Apple
  /// 2.1(b)). The lifter asked for Pro, so restore it and say so; a restore
  /// that finds nothing says it calmly. A guest gets [ProNotice.ownedAsGuest]
  /// instead: the restore could move an account's Pro to them.
  Future<bool> _restoreOwned() async {
    try {
      await _applyAnswer(await _billing.restore());
    } on BillingFailure catch (f) {
      _report(BillingProblem('restore', f.code));
      _error = f.code;
      return false;
    }
    _notice = hasPurchase ? ProNotice.restored : ProNotice.ownedElsewhere;
    return hasPurchase;
  }

  /// Whether the store's customer is this phone's account before money
  /// moves: the signed-in uid, or an anonymous one for a guest. A paid
  /// trial landed on an anonymous id in Masareefy when a failed `logIn` was
  /// only logged (lesson 4). One more `logIn` (or `logOut`) when it isn't,
  /// and otherwise nothing is bought or restored. Before the account is
  /// known ([setUser] not called yet) there is nothing to check against.
  Future<bool> _identified() async {
    if (!_userKnown) return true;
    final uid = _uid;
    try {
      if (await _billing.isIdentifiedAs(uid)) return true;
      await _applyAnswer(await _billing.identify(uid));
      if (await _billing.isIdentifiedAs(uid)) return true;
    } on BillingFailure catch (f) {
      debugPrint('Store identity not confirmed: $f');
    }
    _report(const BillingProblem('identity', BillingErrorCode.notIdentified));
    _error = BillingErrorCode.notIdentified;
    return false;
  }

  /// Restore purchases (always the user's choice, never automatic).
  Future<bool> restore() async {
    if (_busy != null) return false;
    _begin(ProTask.restore);
    try {
      if (!await _ensureBilling()) {
        _error = _billingFailure ?? BillingErrorCode.storeUnavailable;
        return false;
      }
      if (!await _identified()) return false;
      await _applyAnswer(await _billing.restore());
      _notice = hasPurchase ? ProNotice.restored : ProNotice.nothingToRestore;
      return hasPurchase;
    } on BillingFailure catch (f) {
      _report(BillingProblem('restore', f.code));
      _error = f.code;
      return false;
    } finally {
      _end();
    }
  }

  /// Where to manage or cancel the subscription.
  Future<Uri> managementUrl() async {
    Uri? url;
    if (_billingReady) url = await _billing.managementUrl();
    final cached = store?.managementUrl;
    url ??= cached == null ? null : Uri.tryParse(cached);
    return url ??
        BillingConfig.fallbackManagementUrl(
          defaultTargetPlatform,
          packageName: BillingConfig.androidPackageName,
        );
  }

  /// Shows the store's billing messages, but only where Pro may come up and
  /// never during a workout.
  Future<void> showStoreMessages({required UpsellPlace place, bool inWorkout = false}) async {
    if (inWorkout || !UpsellPolicy.allowsProGate(place) || !_billingReady) return;
    await _billing.showStoreMessages();
  }

  // ---- time ---------------------------------------------------------------------------------

  /// Pro is looked at again the moment a subscription expires and when its
  /// offline grace ends (audit D6): until then nothing rebuilt before the
  /// store spoke or a screen did, so the Pro look and features stayed on.
  void _scheduleChange() {
    _changeTimer?.cancel();
    _changeTimer = null;
    final make = _timer;
    final at = _ent.nextChangeAt(_now());
    if (make == null || at == null || _disposed) return;
    // A moment past the edge, so the clock reads beyond it.
    var wait = at.difference(_now()) + const Duration(seconds: 1);
    if (wait > _longestWait) wait = _longestWait;
    _changeTimer = make(wait, _onTimeChange);
  }

  void _onTimeChange() {
    _changeTimer = null;
    _notify();
    _scheduleChange();
    // A renewal the store hasn't pushed yet keeps Pro on.
    unawaited(refresh());
  }

  /// After a workout closes (audit D6): the shell's refresh on coming back
  /// to the app skips a workout, so the store is asked here, and an end that
  /// passed meanwhile shows now.
  Future<void> catchUp() async {
    await refresh();
    _notify();
    _scheduleChange();
  }

  // ---- helpers ------------------------------------------------------------------------------

  void clearMessages() {
    if (_error == null && _notice == null) return;
    _error = null;
    _errorPlan = null;
    _notice = null;
    _notify();
  }

  void _begin(ProTask task) {
    _busy = task;
    _error = null;
    _errorPlan = null;
    _notice = null;
    _notify();
  }

  void _end() {
    _busy = null;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _changeTimer?.cancel();
    _sub?.cancel();
    _billing.dispose();
    super.dispose();
  }
}
