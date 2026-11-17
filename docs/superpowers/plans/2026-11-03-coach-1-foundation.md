# Coach 1: Foundation (switch, profile, linking) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Two accounts can link as coach and client (invite code or QR, accept, see each other's
profile and photo live, end), behind the `coach_enabled` switch, with every account able to edit a
profile with a photo and contact details.

**Architecture:** The app writes links only through a new REST function (`coach`, `/api/coach/…`,
Firebase ID token as bearer, built like `functions/src/mcp`: a pure `handle(req, deps)` over the
MCP `Store` so tests run in memory). The app reads links and profiles straight from Firestore
through `StreamProvider`s, allowed by rules that read the link document. Coach screens sit behind
one route guard (signed in, backup on, switch on).

**Tech Stack:** Flutter, Provider (`StreamProvider`, `ChangeNotifier`), Firebase Auth, Firestore,
Storage, Remote Config, Cloud Functions v2 (TypeScript, `node --test`), `@firebase/rules-unit-testing`.
New packages: `mobile_scanner` (QR scan), `qr_flutter` (QR render).

**Spec:** `docs/superpowers/specs/2026-11-03-coach-client-design.md` (§1, §2, §4, §9 guard and
streams, §11 links/profiles/rules, §12 the link functions, §14 the switch). This is plan 1 of 5:

| Plan | Spec steps (§14) |
|---|---|
| **1 Foundation** (this) | 1 profile; 2 linking, rules, streams, guard; the switch |
| 2 Programs and live progress | 3 send program; 4 coach home and client page |
| 3 Notifications | 5 FCM, tap routing, invite app links |
| 4 Check-ins, photos, AI import | 6 check-ins and shared photos; 7 PDF import |
| 5 Threads and coach tools | 8 comments and videos; 9 nutrition, paid-until, flags |

Step 10 (selling the Coach plan) comes after the 15 December demo.

## Global Constraints

- Every user-visible string goes through `tr()`; Arabic goes in `lib/l10n/ar_catalog.dart` /
  `tool/l10n/ar/extra.json` in the same task; `test/l10n/catalog_test.dart` passes.
- `PositionedDirectional` and `EdgeInsetsDirectional` only (`test/l10n/rtl_source_test.dart`). Codes,
  phone numbers and handles render in a forced `TextDirection.ltr`.
- Never run `dart format` on whole files; match each file's comment style (comments say why).
- New packages get an entry in `docs/plan/decisions.md` (`## ` heading with phase, date, source;
  bold one-line decision, then the reason) in the task that adds them.
- Nothing coach-related is visible unless `CoachGate.enabled` is true (spec §14). Profile is not
  coach-related and shows for every signed-in account.
- Coaches never write under `users/{client}`; the client's own rules don't change.
- Functions: region `europe-west1`; Firestore `eur3`. Invite codes: 8 characters from the MCP pairing
  alphabet, shown `XXXX-XXXX`, stored as `coach_invites/{sha256(raw)}`, single use, 7 days.
- Link document id `${coachUid}_${clientUid}`. One active coach per client. A coach can't link to
  their own account. Client limit before step 10: **50** for every coach (spec §14 cut line).
- Run `flutter analyze` and the task's tests after each task; `flutter test`,
  `npm --prefix functions test` and `npm --prefix tool/firestore_rules_test run test:emulator` at the end.
- Offline: every coach call fails within 15 s with a clear line, never a spinner that doesn't end.

## Review Focus

1. **The other side ends the link while this phone shows it** (coach on the client list, client on
   Settings › Coach): the stream flips, the screen shows the unlinked state, no permission-denied
   error surfaces. Test in Task 10.
2. **No network on Invite, Preview or Accept**: one line ("You're offline…") and a Try again;
   nothing half-linked. Tests in Task 9 and Task 11.
3. **A QR or code that isn't a coach invite** (a random URL, an MCP pairing code, a used or expired
   invite, the coach's own code): a specific message for each, never a crash. Tests in Task 7 and
   Task 11.
4. **Signing out while linked** (or deleting the account): streams emit the empty state before the
   Firestore listeners lose permission; deleting the account ends its links. Tests in Task 10 and
   Task 7.
5. **Arabic and large text** on the accept screen and the invite sheet: the code stays one
   left-to-right line, buttons stay reachable at text scale 2.0 on 320×568. Tests in Task 11 and
   Task 12.

---

### Task 1: The coach switch

**Files:**
- Create: `lib/services/cloud/coach_access.dart`, `lib/state/coach_gate.dart`
- Modify: `lib/main.dart` (build `CoachGate`, add `ChangeNotifierProvider.value` in `appProviders`
  as a new optional parameter `CoachGate? coachGate`, defaulting to a gate that is always off),
  `firestore.rules` (`coach_access/{uid}`), `tool/firestore_rules_test/rules.test.mjs`
- Test: `test/state/coach_gate_test.dart`

**Interfaces:**
- Produces:
  - `abstract interface class CoachAccessSource { Future<bool> fleetEnabled(); Future<bool> accountAllowed(String uid); }`
  - `class FirebaseCoachAccessSource implements CoachAccessSource` (Remote Config bool
    `coach_enabled`, default false; Firestore `coach_access/{uid}` exists), `class FakeCoachAccessSource`
    with settable `fleet` and `allowed: Set<String>`.
  - `class CoachGate extends ChangeNotifier { CoachGate({required AccountController account, required CoachAccessSource source}); bool get enabled; Future<void> refresh(); }`
    — re-checks when the signed-in uid changes and on `refresh()`; `enabled` is false while signed
    out, while checking, and on any error.

- [ ] **Step 1: Write the failing tests** in `test/state/coach_gate_test.dart`:
  `off when signed out`, `off when fleet off even if allowed`, `on when fleet on and uid allowed`,
  `turns off on sign-out and back on for an allowed account`, `off when the source throws`.
- [ ] **Step 2: Run** `flutter test test/state/coach_gate_test.dart` — expect FAIL (no `CoachGate`).
- [ ] **Step 3: Implement** the three classes; wire into `main.dart` after `account` exists.
- [ ] **Step 4: Rules**: `match /coach_access/{uid} { allow get: if isOwner(uid); allow list, write: if false; }`
  plus rules tests `coach_access: owner can read own`, `cannot read another's`, `cannot write own`.
- [ ] **Step 5: Run** the Dart test and `npm --prefix tool/firestore_rules_test run test:emulator` — PASS.
- [ ] **Step 6: Commit** `Coach switch: coach_enabled and coach_access/{uid} (plan coach-1 T1)`.

### Task 2: Protected routes

**Files:**
- Create: `lib/widgets/route_guard.dart`
- Modify: `lib/app_routes.dart` (add `static Widget guarded(Set<RouteNeed> needs, WidgetBuilder builder)`
  used by the new routes; document it in the class comment table)
- Test: `test/widgets/route_guard_test.dart`

**Interfaces:**
- Produces:
  - `enum RouteNeed { signedIn, backupOn, coach }`
  - `class RouteGuard extends StatelessWidget { const RouteGuard({required Set<RouteNeed> needs, required WidgetBuilder builder}); }`
    — reads `AccountController` and `CoachGate`. Missing `signedIn`: a page with a short line and
    **Sign in** (pushes `AccountScreen.route()`); missing `backupOn`: **Turn on Back up & sync**
    (`openBackupScreen`); missing `coach`: pops back with nothing shown. Once satisfied it builds
    `builder` in place, so the lifter lands on the route they asked for.

- [ ] **Step 1: Failing widget tests** (use `pumpApp` from `test/support/harness.dart` with
  `FakeAuthService`): `signed out shows Sign in and not the child`, `after signing in the child shows
  without navigating again`, `signed in with backup off shows the backup prompt`,
  `coach need with gate off pops`, `all needs met shows the child`.
- [ ] **Step 2: Run** `flutter test test/widgets/route_guard_test.dart` — FAIL.
- [ ] **Step 3: Implement** `RouteGuard` and `AppRoutes.guarded`.
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `Route guard for signed-in, backup and coach routes (coach-1 T2)`.

### Task 3: The public profile document

**Files:**
- Create: `lib/models/public_profile.dart`, `lib/services/cloud/public_profiles.dart`
- Modify: `firestore.rules` (`profiles/{uid}`), `tool/firestore_rules_test/rules.test.mjs`
- Test: `test/models/public_profile_test.dart`, `test/cloud/public_profiles_test.dart`

**Interfaces:**
- Produces:
  - `@immutable class PublicProfile { uid, String name, int? photoVersion, String? whatsapp, String? phone, String? instagram, String? bio, String? gym; Map<String, Object?> toJson(); factory PublicProfile.fromJson(String uid, Map<String, Object?>); PublicProfile copyWith(...); }`
  - `abstract final class ProfileLimits { static const name = 100, bio = 140, gym = 60; static final phone = RegExp(r'^\+[1-9][0-9]{7,14}$'); static final instagram = RegExp(r'^[A-Za-z0-9._]{1,30}$'); }`
    and `static String? normalizePhone(String input)` (strips spaces, dashes, brackets; a leading
    `0` with an Egyptian mobile prefix `01[0125]` becomes `+20`; returns null when invalid).
  - `abstract interface class PublicProfiles { Future<void> save(PublicProfile p); Stream<PublicProfile?> watch(String uid); Future<void> delete(String uid); }`
    with `FirestorePublicProfiles` and `FakePublicProfiles` (enforces the same limits).

- [ ] **Step 1: Failing tests**: `normalizePhone('010 1234 5678') == '+201012345678'`,
  `normalizePhone('+44 7700 900123') == '+447700900123'`, `normalizePhone('12') == null`,
  `instagram accepts 'omar.lifts' and rejects 'omar lifts'`, `round-trips through toJson`,
  `fake refuses a 141-character bio`.
- [ ] **Step 2: Run** `flutter test test/models/public_profile_test.dart test/cloud/public_profiles_test.dart` — FAIL.
- [ ] **Step 3: Implement**. The account's display name is mirrored into `name` whenever
  `AccountName` changes (hook in `lib/state/account_name.dart`, only when signed in).
- [ ] **Step 4: Rules**: `validProfile(data)` (keys `hasOnly` the seven fields, the limits above
  with `matches`), `allow read: if isOwner(uid)` for now (Task 8 adds linked readers),
  `allow create, update: if isOwner(uid) && validProfile(request.resource.data)`, `allow delete: if isOwner(uid)`.
  Rules tests: owner writes a valid one; a 141-character bio, a phone `0101234`, an extra key, and
  another user's write all fail.
- [ ] **Step 5: Run** both test suites — PASS.
- [ ] **Step 6: Commit** `Public profile document profiles/{uid} (coach-1 T3)`.

### Task 4: Avatar storage

**Files:**
- Create: `lib/services/cloud/avatar_storage.dart` (interface, Firebase, fake), `lib/widgets/profile_avatar.dart`
- Modify: `storage.rules`, `tool/firestore_rules_test/storage.test.mjs`,
  `lib/services/photo_service.dart` (add `Future<XFile?> takeAvatarPhoto()` and
  `Future<XFile?> chooseAvatarPhoto()`: max 512 × 512, quality 85)
- Test: `test/cloud/avatar_storage_test.dart`, `test/widgets/profile_avatar_test.dart`

**Interfaces:**
- Produces:
  - `abstract class AvatarStorage { static const maxBytes = 1024 * 1024; static String pathOf(String uid, int version) => 'users/$uid/avatar/$version.jpg'; Future<void> upload(String uid, int version, File jpeg); Future<File?> cached(String uid, int version); Future<void> deleteAll(String uid); }`
    — `cached` downloads once into `documents/avatars/${uid}_$version.jpg` and returns the local
    file afterwards (the local cache), null when there is none or offline with nothing cached.
  - `class ProfileAvatar extends StatelessWidget { const ProfileAvatar({required String uid, int? version, required String name, double size = 40}); }`
    — a circle with the image (`BoxFit.cover`) or the name's initial on the palette's accent.

- [ ] **Step 1: Failing tests**: `second cached() call does not download again`, `cached() offline
  with no file returns null`, `upload refuses over 1 MB`, `ProfileAvatar shows the initial without a
  version`, `ProfileAvatar shows the image when cached`.
- [ ] **Step 2: Run** `flutter test test/cloud/avatar_storage_test.dart test/widgets/profile_avatar_test.dart` — FAIL.
- [ ] **Step 3: Implement**; upload sets `contentType: image/jpeg`; uploading version N deletes
  versions below N.
- [ ] **Step 4: Storage rules**: `match /users/{userId}/avatar/{file}`: write and delete by the owner,
  `file.matches('^[0-9]{1,13}\\.jpg$')`, size under 1 MB, `image/jpeg`; read by the owner (Task 8
  adds linked readers). Storage rules tests for each.
- [ ] **Step 5: Run** Dart and storage-rules tests — PASS.
- [ ] **Step 6: Commit** `Avatar storage with a local cache (coach-1 T4)`.

### Task 5: Profile screen

**Files:**
- Create: `lib/state/profile_controller.dart`, `lib/screens/profile_screen.dart`
- Modify: `lib/app_routes.dart` (`profile = '/profile'`, `guarded({RouteNeed.signedIn})`),
  `lib/screens/account_screen.dart` (a **Profile** row at the top for a signed-in account),
  `lib/main.dart` (build and provide `ProfileController`), Arabic catalog
- Test: `test/state/profile_controller_test.dart`, `test/screens/profile_screen_test.dart`

**Interfaces:**
- Consumes: `PublicProfiles` (T3), `AvatarStorage`, `PhotoService.takeAvatarPhoto/chooseAvatarPhoto` (T4),
  `CoachGate` (T1), `AccountController`, `AccountName`.
- Produces: `class ProfileController extends ChangeNotifier { PublicProfile? get profile; bool get busy; String? get error; Future<bool> save({required String name, String? whatsapp, String? phone, String? instagram, String? bio, String? gym}); Future<bool> setPhoto(XFile file); Future<bool> removePhoto(); }`
  — `setPhoto` uploads as version `clock.now().millisecondsSinceEpoch`, then saves the profile;
  `name` saves through `AccountController.saveName` too, so the display name stays one value.

- [ ] **Step 1: Failing tests**: controller `save normalizes the phone and mirrors the name`,
  `setPhoto uploads then writes photoVersion`, `offline save sets error and keeps the fields`;
  screen `invalid WhatsApp shows "Enter the number with its country code, like +20 10…"`,
  `bio and gym fields show only when CoachGate is on`, `Arabic: the phone field is LTR`.
- [ ] **Step 2: Run** `flutter test test/state/profile_controller_test.dart test/screens/profile_screen_test.dart` — FAIL.
- [ ] **Step 3: Implement** the controller and screen: avatar with **Change photo** (camera /
  gallery chooser like `measurement_sheet.dart`'s), **Remove photo**, name, WhatsApp, phone,
  Instagram, then bio and gym when the gate is on; **Save** pinned; loading, error and saved states.
- [ ] **Step 4: Run** — PASS, plus `flutter test test/l10n/catalog_test.dart`.
- [ ] **Step 5: Commit** `Profile screen: photo, name and contact (coach-1 T5)`.

### Task 6: The coach API and invites (functions)

**Files:**
- Create: `functions/src/coach/server.ts`, `functions/src/coach/invites.ts`, `functions/test/coach.test.ts`
- Modify: `functions/src/index.ts` (export `coach = onRequest({ region: 'europe-west1', cors: false, maxInstances: 10 }, …)`
  wired like `mcp` with `FirestoreStore`, `verifyIdToken`), `firebase.json` (rewrite
  `/api/coach/**` → function `coach`, and `/c/**` → `/c/index.html`), `docs/site/c/index.html`
  (static page: "Open AGAIN › Settings › Coach and enter this code", the code read from the path,
  store buttons)

**Interfaces:**
- Consumes: `Store`, `MemoryStore`, `serverTime` from `functions/src/mcp/store.ts`; the pairing
  alphabet and `sha256` helper from `functions/src/mcp/oauth.ts` (export them if needed).
- Produces:
  - `export async function handle(req: Request, deps: CoachDeps): Promise<Response>` with
    `CoachDeps = { store: Store; verifyIdToken(token: string): Promise<string | null>; now(): number }`.
  - Every route needs `Authorization: Bearer <idToken>` → 401 `{error:'signedOut'}`; the caller's
    `coach_access/{uid}` must exist → 403 `{error:'notAllowed'}`; bodies are JSON; errors are
    `{error: <code>}` with 400/403/404/409/410.
  - `POST /api/coach/invites` → 201 `{code:'XXXX-XXXX', link:'https://againgym.web.app/c/XXXXXXXX', expiresAt:number}`;
    writes `coach_invites/{sha256(raw)}` `{coachUid, createdAt, expiresAt}`; at most 20 unused
    invites per coach (409 `tooManyInvites`).

- [ ] **Step 1: Failing tests** in `functions/test/coach.test.ts` (MemoryStore): `no token → 401`,
  `bad token → 401`, `no coach_access → 403`, `creates an invite whose hash is stored, not the code`,
  `code uses the pairing alphabet and XXXX-XXXX form`, `expires in 7 days`, `21st unused invite → 409`.
- [ ] **Step 2: Run** `npm --prefix functions test` — FAIL.
- [ ] **Step 3: Implement** `server.ts` routing and `invites.ts`.
- [ ] **Step 4: Run** — PASS; `npm --prefix functions run build` compiles.
- [ ] **Step 5: Commit** `Coach REST API and invites (coach-1 T6)`.

### Task 7: Preview, accept and end (functions)

**Files:**
- Create: `functions/src/coach/links.ts`
- Modify: `functions/src/coach/server.ts`, `functions/src/cleanup.ts` (account deletion ends its
  links as coach and as client, deletes its invites and `profiles/{uid}`; avatar files are already
  under `users/{uid}/`), `functions/test/coach.test.ts`, `functions/test/cleanup.test.ts`

**Interfaces:**
- Produces:
  - `POST /api/coach/invites/preview {code}` → 200 `{coach:{uid, name, bio?, gym?, avatarJpeg?: base64}}`
    (the avatar read with the Admin SDK so a not-yet-linked client can see it).
  - `POST /api/coach/links/accept {code, body: boolean}` → 201 `{linkId}`; in one transaction: marks
    the invite used, writes `coachLinks/{coach}_{client}` `{coachUid, clientUid, status:'active', scopes:{body}, createdAt: serverTime, endedAt: null, notifyWorkouts:false, notifyPRs:false}`
    (re-accepting an ended link reactivates the same document).
  - `POST /api/coach/links/{linkId}/end` (either side) → 200; sets `status:'ended'`, `endedAt: serverTime`.
  - Error codes: `invalidCode` (unknown or malformed, 404), `expired` (410), `used` (410),
    `ownCode` (400), `alreadyCoached` (409, another active coach), `coachFull` (409, 50 active),
    `notYourLink` (403), `notAllowed` (403; the client needs no `coach_access`, only the coach does —
    the client side of preview/accept/end is open to any signed-in account).

- [ ] **Step 1: Failing tests**: `preview returns name and avatar`, `preview of expired → 410 expired`,
  `accept creates the link with body scope`, `accept twice → 410 used`, `own code → 400 ownCode`,
  `client with another active coach → 409 alreadyCoached`, `51st client → 409 coachFull`,
  `end by client`, `end by coach`, `end by a stranger → 403`, `re-accept after end reactivates`,
  `accept writes nothing when it fails` (store unchanged), cleanup `deleting a coach ends links and
  deletes invites and profile`, `deleting a client ends its link`.
- [ ] **Step 2: Run** `npm --prefix functions test` — FAIL.
- [ ] **Step 3: Implement** `links.ts`; only the coach side of `invites` checks `coach_access`.
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `Coach links: preview, accept, end; account deletion ends links (coach-1 T7)`.

### Task 8: Rules for links and linked readers

**Files:**
- Modify: `firestore.rules`, `storage.rules`, `tool/firestore_rules_test/rules.test.mjs`,
  `tool/firestore_rules_test/storage.test.mjs`

**Interfaces:**
- Produces (rules helpers): `function activeLink(coach, client)` (`exists` and
  `get(/…/coachLinks/$(coach + '_' + client)).data.status == 'active'`), `function linked(a, b)`
  (`activeLink(a, b) || activeLink(b, a)`); Storage uses `firestore.get` with the same paths.

- [ ] **Step 1: Failing rules tests**:
  - `coachLinks`: coach and client can `get` and `list` their own (queries `where coachUid == me`
    and `where clientUid == me`); a stranger can't; nobody can `create` or `delete`; the client can
    update only `scopes.body` and `status` from `active` to `ended` with `endedAt == request.time`;
    the coach can't update anything (ending goes through the function).
  - `profiles/{uid}`: readable by the other side of an active link; not after it ends; not by a
    stranger.
  - Storage `users/{uid}/avatar/{file}`: same readers as the profile.
  - `users/{client}/…`: unchanged; a coach with an active link still can't read anything there yet
    (plan 2 adds the coach's reads with their own tests).
- [ ] **Step 2: Run** `npm --prefix tool/firestore_rules_test run test:emulator` — FAIL.
- [ ] **Step 3: Implement** the rules.
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `Rules: coach links, linked profile and avatar readers (coach-1 T8)`.

### Task 9: The app's coach API client

**Files:**
- Create: `lib/services/cloud/coach_api.dart`
- Test: `test/cloud/coach_api_test.dart` (with `package:http/testing.dart` `MockClient`)

**Interfaces:**
- Consumes: the routes and error codes of Task 6 and Task 7.
- Produces:
  - `enum CoachApiError { signedOut, offline, notAllowed, invalidCode, expired, used, ownCode, alreadyCoached, coachFull, tooManyInvites, notYourLink, server }`
    and `class CoachApiException implements Exception { final CoachApiError error; }`.
  - `class CoachInvite { final String code; final Uri link; final DateTime expiresAt; }`,
    `class CoachPreview { final String uid, name; final String? bio, gym; final Uint8List? avatarJpeg; }`.
  - `class CoachApi { CoachApi({http.Client? client, String origin = McpConnect.origin, required Future<String?> Function() idToken}); Future<CoachInvite> createInvite(); Future<CoachPreview> preview(String code); Future<String> accept(String code, {required bool body}); Future<void> end(String linkId); }`
    — 15 s timeout → `offline`; `ClientException`/`SocketException` → `offline`; unknown codes → `server`.
  - `static String? CoachApi.codeFrom(String scanned)` — accepts `XXXX-XXXX`, `XXXXXXXX`, lower case,
    and `https://againgym.web.app/c/XXXXXXXX`; returns the 8 raw characters or null for anything else
    (an MCP pairing code has the same shape, so the server's `invalidCode` covers it).

- [ ] **Step 1: Failing tests**: each error code maps to its enum value; timeout → `offline`;
  `codeFrom` for the five accepted forms and for `https://example.com/c/ABCD2345`, `hello`, `''` → null.
- [ ] **Step 2: Run** `flutter test test/cloud/coach_api_test.dart` — FAIL.
- [ ] **Step 3: Implement**; provide `CoachApi` in `appProviders` (`account.idToken`).
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `Coach API client (coach-1 T9)`.

### Task 10: Live streams of links and profiles

**Files:**
- Create: `lib/models/coach_link.dart`, `lib/services/cloud/coach_links.dart` (interface, Firestore,
  fake), `lib/state/coach_streams.dart`
- Modify: `lib/main.dart` (`appProviders`: two `StreamProvider`s, below `AccountController` and `CoachGate`)
- Test: `test/state/coach_streams_test.dart`

**Interfaces:**
- Consumes: `PublicProfiles.watch` (T3), `CoachGate` (T1), `AccountController`.
- Produces:
  - `@immutable class CoachLink { id, coachUid, clientUid, bool active, bool shareBody, DateTime createdAt, DateTime? endedAt; factory CoachLink.fromJson(String id, Map<String, Object?>); }`
  - `abstract interface class CoachLinks { Stream<CoachLink?> coachOf(String clientUid); Stream<List<CoachLink>> clientsOf(String coachUid); Future<void> setShareBody(String linkId, bool on); Future<void> endAsClient(String linkId); }`
    (`endAsClient` is the client's direct rules-allowed write; the coach ends through `CoachApi.end`).
  - `sealed class MyCoach { }` with `MyCoachLoading`, `NoCoach`, `HasCoach(CoachLink link, PublicProfile? coach)`, `MyCoachError(Object error)`.
  - `class ClientSummary { final CoachLink link; final PublicProfile? profile; }`
  - `Stream<MyCoach> myCoachStream(...)` and `Stream<List<ClientSummary>> myClientsStream(...)` in
  - `class FakeCoachApi implements CoachApi` (same file as `FakeCoachLinks`): invites, preview,
    accept and end applied to a `FakeCoachLinks` and `FakePublicProfiles` with the error codes of
    Task 7, for widget and flow tests (make `CoachApi` an interface-shaped class so this compiles).
  - `coach_streams.dart`, following the signed-in uid (switching streams on account change,
    emitting `NoCoach` / `[]` at once on sign-out or gate off), and the providers
    `StreamProvider<MyCoach>(initialData: MyCoachLoading())` and
    `StreamProvider<List<ClientSummary>>(initialData: const [])`.

- [ ] **Step 1: Failing tests** (fakes): `client sees HasCoach with the coach's profile`,
  `profile change updates without a new link event`, `link ended → NoCoach`, `sign-out → NoCoach
  before the fake listener is cancelled`, `coach sees clients sorted by createdAt, newest first`,
  `gate off → [] and NoCoach`, `a stream error → MyCoachError, then recovers on the next event`.
- [ ] **Step 2: Run** `flutter test test/state/coach_streams_test.dart` — FAIL.
- [ ] **Step 3: Implement** with Firestore queries `coachLinks where clientUid == uid and status == 'active' limit 1`
  and `where coachUid == uid and status == 'active'`; add the two composite indexes to
  `firestore.indexes.json`.
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `StreamProviders for my coach and my clients (coach-1 T10)`.

### Task 11: Client side: Settings › Coach and accepting

**Files:**
- Create: `lib/state/client_coach_controller.dart`, `lib/screens/coach/my_coach_screen.dart`,
  `lib/screens/coach/accept_coach_screen.dart`, `lib/screens/coach/scan_code_screen.dart`,
  `lib/widgets/contact_buttons.dart`
- Modify: `pubspec.yaml` (`mobile_scanner`), `docs/plan/decisions.md`, `lib/app_routes.dart`
  (`myCoach = '/coach/mine'`, `acceptCoach = '/coach/accept'` with `{'code': String}`, both
  `guarded({signedIn, backupOn, coach})`), `lib/screens/settings_screen.dart` (a **Coach** row when the
  gate is on), Arabic catalog
- Test: `test/state/client_coach_controller_test.dart`, `test/screens/coach/my_coach_screen_test.dart`,
  `test/screens/coach/accept_coach_screen_test.dart`

**Interfaces:**
- Consumes: `CoachApi` (T9), `CoachLinks` and `MyCoach` (T10), `AccountController.setBodyDataConsent`,
  `ProfileAvatar` (T4).
- Produces:
  - `class ClientCoachController extends ChangeNotifier { Future<CoachPreview?> preview(String code); Future<bool> accept(String code, {required bool body}); Future<bool> setShareBody(bool on); Future<bool> end(); CoachApiError? get error; bool get busy; }`
    — `accept(body: true)` and `setShareBody(true)` first turn on body-data consent when it is off.
    `setShareBody` and `end` are the client's own rules-allowed writes (`CoachLinks.setShareBody`,
    `CoachLinks.endAsClient`), so they also work from Firestore's offline queue; only the coach ends
    through `CoachApi.end`.
  - `class ContactButtons extends StatelessWidget { const ContactButtons(PublicProfile profile); }`
    — WhatsApp `https://wa.me/<digits>`, phone `tel:`, Instagram `https://instagram.com/<handle>`,
    each shown only when set, via `url_launcher`.
  - Copy for each `CoachApiError` (in one `String messageFor(CoachApiError)`): `invalidCode` "That
    isn't an AGAIN coach code. Check it with your coach.", `expired` "This invite has expired. Ask
    your coach for a new one.", `used` "This invite was already used.", `ownCode` "That's your own
    invite.", `alreadyCoached` "You already have a coach. End that first in Settings › Coach.",
    `coachFull` "Your coach's plan is full.", `offline` "You're offline. Connect and try again.",
    others "Something went wrong. Try again."

- [ ] **Step 1: Failing tests**: controller `accept with body turns on body consent first`,
  `offline accept leaves no link and sets offline`; my-coach screen `no coach shows Scan code and
  Enter code`, `HasCoach shows avatar, name, contact buttons, the body switch and End coaching`,
  `End coaching asks to confirm then shows the unlinked state`, `the coach ending the link while
  open shows the unlinked state`; accept screen `shows what the coach will see and the photo
  line "Photos: only the ones you choose to share"`, `each error code shows its line`,
  `Arabic at text scale 2.0 on 320×568: Accept reachable, code LTR`.
- [ ] **Step 2: Run** the three test files — FAIL.
- [ ] **Step 3: Implement**. Scan screen uses `mobile_scanner` and `CoachApi.codeFrom`; a code it
  can't read shows the `invalidCode` line and keeps scanning. Enter code is a text field formatting
  to `XXXX-XXXX` as typed. Add the `decisions.md` entry for `mobile_scanner`.
- [ ] **Step 4: Run** — PASS, plus `flutter test test/l10n`.
- [ ] **Step 5: Commit** `Client side: Settings › Coach, scan or enter a code, accept, end (coach-1 T11)`.

### Task 12: Coach side: Clients and inviting

**Files:**
- Create: `lib/state/coach_controller.dart`, `lib/screens/coach/clients_screen.dart`,
  `lib/screens/coach/invite_sheet.dart`
- Modify: `pubspec.yaml` (`qr_flutter`), `docs/plan/decisions.md`, `lib/app_routes.dart`
  (`clients = '/coach/clients'`, `guarded({signedIn, backupOn, coach})`), the avatar/drawer menu
  that opens Settings (a **Clients** entry when the gate is on), Arabic catalog
- Test: `test/state/coach_controller_test.dart`, `test/screens/coach/clients_screen_test.dart`

**Interfaces:**
- Consumes: `CoachApi` (T9), `List<ClientSummary>` provider (T10), `ProfileAvatar`, `ContactButtons`, `FileSharer`.
- Produces: `class CoachController extends ChangeNotifier { Future<CoachInvite?> invite(); Future<bool> remove(String linkId); CoachApiError? get error; bool get busy; }`
  (plans 2–5 add to it).

- [ ] **Step 1: Failing tests**: controller `invite returns the code`, `offline invite sets offline`;
  screen `empty shows "Invite your first client"`, `rows show avatar, name and "Since 3 Nov"`,
  `a new client appears live`, `Remove asks to confirm then the row disappears`, invite sheet
  `shows XXXX-XXXX, a QR of the link, Share and Copy`, `Arabic at text scale 2.0: code on one LTR line`.
- [ ] **Step 2: Run** the two test files — FAIL.
- [ ] **Step 3: Implement**. The sheet's Share sends "Join me on AGAIN: <link> (code XXXX-XXXX)"
  as text through `FileSharer` (add `Future<void> shareText(String text)` to it and its fake if it
  has none; `share_plus` is already a dependency). The list is centred at max 720 px wide so it reads on a tablet.
  Add the `decisions.md` entry for `qr_flutter`.
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `Coach side: Clients list and invite sheet with QR (coach-1 T12)`.

### Task 13: Two accounts end to end

**Files:**
- Create: `test/coach/two_accounts_flow_test.dart`
- Modify: `docs/plan/manual-steps.md` (deploying `coach`, rules, indexes, the `coach_enabled`
  Remote Config parameter and the `coach_access` documents for the demo accounts),
  `docs/plan/coach.md` (a line at the top of §2 pointing to the spec)

**Interfaces:**
- Consumes: everything above, with fakes: two `pumpApp` harnesses (coach and client accounts,
  each with its own `FakeAuthService`) sharing one `FakeCoachLinks`, one `FakePublicProfiles`, one
  fake `AvatarStorage`, and one `FakeCoachApi` (T10).

- [ ] **Step 1: Write the test**: coach (allowed) edits profile with a photo → invites → client
  enters the code → preview shows the coach's name and photo → accepts with body off → the coach's
  list shows the client live → the client's Settings › Coach shows the coach with WhatsApp → the
  client turns body on (consent turns on) → the coach removes the client → the client sees the
  unlinked state.
- [ ] **Step 2: Run** `flutter test test/coach/two_accounts_flow_test.dart` — PASS (fix what fails).
- [ ] **Step 3: Run the whole suite**: `flutter analyze`, `flutter test`,
  `npm --prefix functions test`, `npm --prefix tool/firestore_rules_test run test:emulator` — all PASS.
- [ ] **Step 4: Commit** `Coach foundation: two-account flow test and deploy steps (coach-1 T13)`.

**Owner STOP after this plan:** deploy the function, rules and indexes, create the `coach_enabled`
Remote Config parameter (true) and `coach_access/{uid}` for the two demo accounts, then try the
flow on two phones before plan 2.
