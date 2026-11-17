# Coach 3: Notifications and invite links Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The coach and the client hear about each other's actions through FCM pushes (invite
accepted, program sent or updated, workout finished, new PR, link ended), in the recipient's
language, shown as an in-app banner in the foreground and a system notification otherwise; a tap
opens the right screen, safely when the link ended, the account changed or the app was closed;
and an invite link `againgym.web.app/c/XXXXXXXX` opens the accept screen in the app.

**Architecture:** Pushes are sent by Firestore triggers (v1, `europe-west1`) on documents that
already exist or that this plan adds: `coachLinks/{id}` (accepted, ended), `users/{client}/coachPrograms/{id}`
(sent) and a new `users/{client}/coachEvents/{sessionId}` that the client's phone writes after the
finished workout has synced (with its PR count, computed by the app's own `WorkoutSummary`). Each
trigger is a pure function over the MCP `Store` and a `Messenger`, so tests run in memory. The
phone keeps its FCM token and language in a new owner-only `users/{uid}/pushTokens/{installId}`,
only while `CoachGate` is on. One widget in `AppGate` (beside `LiveActivityLinks`) turns
foreground messages into banners and taps and invite links into named routes, after the coach
switch and the link streams have settled.

**Tech Stack:** Flutter, Provider, Firebase Auth/Firestore, `firebase_messaging` (new),
`flutter_local_notifications` (existing; the Android channel), Cloud Functions v1 Firestore
triggers and v2 HTTPS (TypeScript, `node --test`), `firebase-admin` messaging,
`@firebase/rules-unit-testing`, native method channels (Swift, Kotlin) for app links.

**Spec:** `docs/superpowers/specs/2026-11-03-coach-client-design.md` (§2 the invite link, §8
notifications, §9 routes and guard, §11 rules, §12 triggers, §14 step 5, §15). Plans 1 and 2 (what
exists): `docs/superpowers/plans/2026-11-03-coach-1-foundation.md`,
`docs/superpowers/plans/2026-11-04-coach-2-programs-progress.md`; their rulings
(`.superpowers/sdd/2026-11-03-coach-1-foundation/progress.md` Rulings 1–11,
`.superpowers/sdd/2026-11-04-coach-2-programs-progress/rulings.md` P1–P26) bind here. This is plan 3 of 5:

| Plan | Spec steps (§14) |
|---|---|
| 1 Foundation (done) | 1 profile; 2 linking, rules, streams, guard; the switch |
| 2 Programs and live progress (done) | 3 send program; 4 coach home and client page |
| **3 Notifications** (this) | 5 FCM, tap routing, invite app links; the events so far |
| 4 Check-ins, photos, AI import | 6 check-ins and shared photos; 7 PDF import |
| 5 Threads and coach tools | 8 comments and videos; 9 nutrition, paid-until, flags |

Out of scope here: the §8 events of later steps (check-in requested, reminder and submitted;
photos shared; comment or reply; form video; nutrition targets; paid-until). Plans 4 and 5 add
them as new `PushKind`s, copy rows and route rows on what this plan builds. Plan 2's in-app "sent
you" card stays; the push adds to it.

## Decisions (each marked "my call" where the spec leaves it open)

- **Tokens live in `users/{uid}/pushTokens/{installId}`, written by the phone itself** (my call,
  spec conflict below): the `devices` registry is replaced whole (`set`) by the sync engine once a
  day and its rule demands `lastSeenAt == request.time`, so a token kept there would be wiped or
  refused; its own owner-only document changes the moment FCM rotates the token, and only the
  owner and the Admin SDK reach it. `{token, lang, platform, updatedAt}`; doc id = the sync install id.
- **The recipient's language is the token document's `lang`** (`'en'` / `'ar'`, my call): the app's
  shown language (`L10n.isArabic`) at registration, rewritten when it changes; copy is chosen per
  device, so two phones in two languages each get their own.
- **Register only while `CoachGate.enabled`** (my call): spec §8 says "when the account is a coach
  or is coached", but a coach with no client yet must hear the first accept; the gate is the
  allow-list (Ruling 7), so nobody else's phone gets a token. FCM auto-init is off on both platforms
  until then, and the token is deleted (`deleteToken`) on sign-out or the gate going off.
- **Pushes come from Firestore triggers, not from the REST handlers** (my call): a client ends a
  link with its own rules-allowed write (plan 1 T11) that no function sees; one trigger per
  document covers every path (function, client write, account deletion).
- **`coachLinks` gains `endedBy`** (my call): the ending function and account clean-up write the
  ender's uid, a client's direct end leaves it `null`, accept clears it; the trigger pushes the side
  that didn't end it (null → the coach).
- **Workout finished and PR come from a phone-written event** (my call): records need the client's
  whole history and the app's `PrService` rules; a server port would disagree with what the client
  sees. After finishing, the client's phone keeps `{sessionId, finishedAt}` and, after the next sync
  run that leaves nothing pending, writes `users/{uid}/coachEvents/{sessionId}`
  `{kind:'workoutFinished', finishedAt, prs, at}` (create-only, so a retry can't push twice).
  `prs` = `WorkoutSummary.recordsOf(...).length`, the summary's headline records.
- **One push per workout** (my call): PR switch on and `prs > 0` → the PR push; else workouts switch
  on → the workout push; both on → only the PR push. A workout that reaches the server more than
  12 h after it finished pushes nothing (the coach sees it on Clients).
- **No quiet hours or rate limit** (my call; spec silent): every push answers one deliberate act of
  the other person; Focus / Do Not Disturb are the phone's. Repeats collapse on the device instead:
  each push carries a tag (Android `tag`, iOS `apns-collapse-id`) of the first 32 hex characters of
  `sha256(group + '|' + linkId)`, groups `program`, `link`, `workout|<sessionId>`, so a newer
  program send replaces the older notification.
- **Notification copy is fixed in the function, per language** (exact table in Task 1), with
  names wrapped in Unicode isolates (U+2068 … U+2069) in Arabic. Titles carry names and the program
  name (the spec's own example); never sets, weights or body data. Data payload: `{type, linkId, targetId}` only.
- **Foreground = a SnackBar banner with Open** (my call): the app's existing message surface,
  themed, accessible and RTL-correct; iOS foreground presentation is off so the system banner never
  doubles it. Background and terminated = the system notification from the FCM `notification` block
  (no data-only messages, so no background isolate).
- **The permission prompt** (my call): the OS prompt at most once per install from this feature
  (`push.permissionAsked`), at the two moments a push is first useful: right after the client
  accepts an invite, and when the coach first opens the invite sheet. Never at launch. When denied,
  Settings › Account › Coach and Clients show one line with **Turn on** (the phone's settings).
- **Tap routing** (table in Task 7): the guard waits for the coach switch to settle (plan 1 ledger
  note on Task 2); a client-side tap into a link that is no longer theirs opens Settings › Account ›
  Coach with "That coaching has ended."; a coach-side one lands on Clients through `ClientLinkGate`
  ("You no longer coach this client.", plan 2); a tap for another account opens Settings › Account ›
  Coach with "That notification was for another account."; while signed out, the guard's Sign in.
  Workout and PR taps open the client page with the workout over it (new `/coach/workout`).
- **After a tap-opened program is started, Home's tab is chosen** (my call; plan 2 deferral): a
  `ShellTabs` notifier the shell listens to, since a pushed route's context is not under `MainShell`.
- **Invite app links through a native channel, not a package** (my call): `SceneDelegate` is the
  app's own (scene lifecycle), so link packages that hook the app delegate don't see Universal Links;
  the app already routes file opens and Live Activity taps through its own channels
  (`OpenFileChannel`, `LiveActivityChannel`). `FlutterDeepLinkingEnabled` stays off.
- **Hosting serves our own association files** (my call): `appAssociation: "NONE"` and rewrites from
  `/.well-known/apple-app-site-association`, `/apple-app-site-association` and
  `/.well-known/assetlinks.json` to `docs/site/app-links/*.json` (Hosting ignores dot-folders, `**/.*`).
- **An invite link on an account without the coach switch** says "Coach invites aren't open for
  this account yet." (my call): the lifter asked for coaching by tapping it; silence would look broken.
- **CI vs device**: everything with a fake (functions, rules, Dart widgets, config files) is CI;
  real delivery, the OS prompt, cold-start taps and link verification are manual steps (Task 11).

## Global Constraints

- Everything in plans 1 and 2's Global Constraints still holds (`tr()` with Arabic in the same task
  in `lib/l10n/ar_catalog.dart` / `tool/l10n/ar/extra.json`; `PositionedDirectional` /
  `EdgeInsetsDirectional`; no whole-file `dart format`; region `europe-west1`; offline calls fail
  within 15 s with a line; In-app paths say "Settings › Account › Coach" and "Clients", Ruling 8).
- Nothing coach-related runs or shows unless `CoachGate.enabled` (Ruling 7): no token, no FCM
  auto-init, no permission prompt, no banner. The client app is no heavier for people without a coach.
- Push data is exactly `{type, linkId, targetId}` (strings; `targetId` `''` when none). Never a
  set, weight, body value or note in a payload or a notification.
- `firebase_messaging` is the only new package; it gets a `docs/plan/decisions.md` entry (`## `
  heading with plan, date, source; bold decision, then why), pinned to the version whose Firebase
  iOS SDK equals the one `firebase_remote_config 6.7.0` and `firebase_storage 13.6.0` pin.
- Rules: every new `allow` starts with `isOwner(` (`test/cloud/firebase_config_test.dart`); a coach
  never reads `pushTokens` or `coachEvents`.
- Functions: v1 Firestore triggers (`functions.region('europe-west1').firestore.document(...)`, as
  `deleteUserData` uses v1), pure handlers in `functions/src/coach/`, tests in `functions/test/`
  with `MemoryStore` and a fake `Messenger`; no live FCM call in tests.
- iOS team `7CSS4WLJ7Y`, bundle `com.againgym.app` (`ios/Flutter/AppIdentity.xcconfig`), Android
  `applicationId` `com.againgym.app`; the invite host is `againgym.web.app`, path `/c/<8 chars>`.
- Run `flutter analyze` and the task's tests after each task; `flutter test`,
  `npm --prefix functions test` and `npm --prefix tool/firestore_rules_test run test:emulator` at the end.

## Review Focus

1. **A tap that launches the app from closed**: the coach switch and the link streams are still
   loading; the screen must open once they settle, not pop back to Home (the guard used to pop
   while checking). Tests in Task 6 and Task 7.
2. **A tap into something that no longer applies**: the link ended, the program was replaced, the
   phone is signed into another account, or signed out: the line for each, never a permission error
   or a blank page. Tests in Task 7.
3. **Two phones, a rotated or dead token, a language switch**: each phone gets the push in its own
   language; a token FCM rejects is deleted and the other phone still receives. Tests in Task 1 and Task 4.
4. **A workout finished offline and synced hours later, or the event write retried**: exactly one
   push, none after 12 h, none when the link ended meanwhile or both switches are off. Tests in Task 2 and Task 10.
5. **A push arriving mid-workout or in Arabic at text scale 2.0**: the banner shows over the
   workout without covering its controls for good, reads right to left, and Open pushes over the
   workout so Back returns to it. Test in Task 7.

---

### Task 1: Push copy and sending (functions)

**Files:**
- Create: `functions/src/coach/push.ts`, `functions/test/coach_push.test.ts`,
  `functions/test/fake_messenger.ts` (`FakeMessenger`: records each call, answers from a per-token map; not a `*.test.ts`, so `npm test` doesn't run it)

**Interfaces:**
- Consumes: `Store`, `Data` (`functions/src/mcp/store.ts`), `sha256` (`functions/src/mcp/oauth.ts`).
- Produces:
  - `export type PushKind = 'inviteAccepted' | 'programSent' | 'programUpdated' | 'workoutFinished' | 'newRecord' | 'linkEndedByCoach' | 'linkEndedByClient';`
  - `export type Lang = 'en' | 'ar';` `export const langOf = (v: unknown): Lang => (v === 'ar' ? 'ar' : 'en');`
  - `export interface CopyArgs { client?: string | null; coach?: string | null; program?: string }`
  - `export function pushCopy(kind: PushKind, lang: Lang, args: CopyArgs): { title: string; body: string }`
  - `export interface PushMessage { token: string; title: string; body: string; data: { type: PushKind; linkId: string; targetId: string }; tag: string }`
  - `export type SendResult = { ok: true } | { ok: false; code: string };`
    `export interface Messenger { send(messages: PushMessage[]): Promise<SendResult[]> }` (same order).
  - `export interface PushDeps { store: Store; messenger: Messenger; now(): number }`
  - `export const pushTag = (group: string, linkId: string): string` — `sha256(`${group}|${linkId}`).slice(0, 32)`.
  - `export async function notify(deps: PushDeps, uid: string, kind: PushKind, args: CopyArgs, data: { linkId: string; targetId?: string }, group: string): Promise<number>`
    — reads `users/{uid}/pushTokens/*`, one message per token in that token's `lang`, sends them in
    one call, deletes the token documents whose result code is
    `messaging/registration-token-not-registered` or `messaging/invalid-registration-token`, returns
    how many were accepted; no tokens → 0 and no send call.
  - `export function toFcm(m: PushMessage): object` — the `firebase-admin` `Message`:
    `{token, notification:{title, body}, data, android:{priority:'high', notification:{channelId:'coach', tag}}, apns:{headers:{'apns-collapse-id': tag}, payload:{aps:{sound:'default', 'thread-id': data.linkId}}}}`.
- Copy (exact). `{client}` falls back to "Your client" / "عميلك"; `{coach}` is "Coach {name}" /
  "المدرّب {name}", falling back to "Your coach" / "مدرّبك". In Arabic each name and the program
  name is wrapped in U+2068 … U+2069 (inside the "المدرّب " prefix, around the name only).

| Kind | en title | en body | ar title | ar body |
|---|---|---|---|---|
| inviteAccepted | {client} accepted your invite | See their training in Clients. | قبل {client} دعوتك | تابع تمارينه في العملاء. |
| programSent | {coach} sent you {program} | Open it to see the days and start it. | أرسل لك {coach} {program} | افتحه لترى أيامه وابدأه. |
| programUpdated | {coach} sent a new version of {program} | Nothing changes until you use it. | أرسل {coach} نسخة جديدة من {program} | لن يتغير شيء حتى تستخدمها. |
| workoutFinished | {client} finished a workout | Tap to see the sets. | أنهى {client} تمرينًا | اضغط لترى المجموعات. |
| newRecord | {client} set a personal record | Tap to see the workout. | حقق {client} رقمًا قياسيًا شخصيًا | اضغط لترى التمرين. |
| linkEndedByCoach (to client) | {coach} ended coaching | Your routines and workouts stay yours. | أنهى {coach} التدريب | تبقى روتيناتك وتمارينك لك. |
| linkEndedByClient (to coach) | {client} ended coaching | They're no longer in your Clients. | أنهى {client} التدريب | لم يعد ضمن عملائك. |

- [ ] **Step 1: Failing tests** in `functions/test/coach_push.test.ts` (with `FakeMessenger`):
  - `copy: programSent in English`:
    `assert.deepEqual(pushCopy('programSent', 'en', { coach: 'Karim', program: 'Push Pull Legs' }), { title: 'Coach Karim sent you Push Pull Legs', body: 'Open it to see the days and start it.' })`
  - `copy: programSent in Arabic isolates the names`:
    `assert.equal(pushCopy('programSent', 'ar', { coach: 'كريم', program: 'Push Pull Legs' }).title, 'أرسل لك المدرّب ⁨كريم⁩ ⁨Push Pull Legs⁩')`
  - `copy: fallbacks` — `pushCopy('inviteAccepted', 'en', { client: null }).title === 'Your client accepted your invite'`;
    `pushCopy('linkEndedByCoach', 'ar', { coach: null }).title === 'أنهى مدرّبك التدريب'`.
  - `copy: every kind has both languages, non-empty` (loop over the seven kinds).
  - `notify sends one message per token in its own language`: tokens `a {lang:'en'}`, `b {lang:'ar'}`
    → `messenger.calls[0].map((m) => m.title)` is `['Mona accepted your invite', 'قبل ⁨Mona⁩ دعوتك']`; returns 2.
  - `data carries only type, linkId and targetId`:
    `assert.deepEqual(Object.keys(m.data).sort(), ['linkId', 'targetId', 'type'])`; `targetId === ''` when not given.
  - `a dead token is deleted, the other kept`: results `[{ok:false, code:'messaging/registration-token-not-registered'}, {ok:true}]`
    → `store.docs.has('users/u1/pushTokens/a') === false`, `b` kept, returns 1.
  - `another error keeps the token` (`messaging/internal-error`).
  - `no tokens: no send call, 0`.
  - `pushTag is 32 hex characters and stable`: `assert.match(pushTag('program', 'c1_u1'), /^[0-9a-f]{32}$/)`.
  - `toFcm puts the tag on both platforms and the channel coach`.
- [ ] **Step 2: Run** `npm --prefix functions test` — FAIL (no `push.ts`).
- [ ] **Step 3: Implement** `push.ts`.
- [ ] **Step 4: Run** `npm --prefix functions test` and `npm --prefix functions run build` — PASS.
- [ ] **Step 5: Commit** `Coach pushes: copy in English and Arabic, sending, dead tokens (coach-3 T1)`.

### Task 2: Triggers, who ended a link, and the notify switches (functions)

**Files:**
- Create: `functions/src/coach/triggers.ts`, `functions/test/coach_triggers.test.ts`
- Modify: `functions/src/coach/links.ts` (`endLink` and `cleanUpCoachData` write `endedBy`;
  `acceptInvite` writes `endedBy: null`; `setNotify`), `functions/src/coach/server.ts` (route),
  `functions/src/index.ts` (three triggers), `functions/test/coach.test.ts`, `functions/test/cleanup.test.ts`

**Interfaces:**
- Consumes: Task 1's `notify`, `PushDeps`, `pushTag`; `CoachError`, `requireCoach`, `parseBody`.
- Produces:
  - `export async function onLinkWritten(deps: PushDeps, id: string, before: Data | null, after: Data | null): Promise<void>`
    — `after.status == 'active'` and `before?.status != 'active'` → `inviteAccepted` to the coach
    (`client` = `profiles/{client}.name`), data `{linkId: id}`, group `link`;
    `before.status == 'active'` and `after.status == 'ended'` → `after.endedBy == coachUid` ?
    `linkEndedByCoach` to the client : `linkEndedByClient` to the coach; anything else nothing.
  - `export async function onProgramCreated(deps: PushDeps, clientUid: string, id: string, doc: Data): Promise<void>`
    — only `status == 'pending'` and the link `doc.linkId` still active; `programUpdated` when
    `doc.update`, else `programSent`; `coach` = `doc.coachName`, `program` = `doc.name`; data
    `{linkId, targetId: id}`; group `program`.
  - `export const eventWindowMs = 12 * 3_600_000;`
    `export async function onWorkoutEvent(deps: PushDeps, clientUid: string, sessionId: string, doc: Data): Promise<void>`
    — `kind == 'workoutFinished'`; the client's active link (`coachLinks where clientUid == uid and status == 'active'`);
    nothing when none, when `deps.now() - doc.finishedAt > eventWindowMs`, or when `doc.pushedAt`
    is set; `prs > 0 && notifyPRs` → `newRecord`, else `notifyWorkouts` → `workoutFinished`; data
    `{linkId, targetId: sessionId}`, group `workout|<sessionId>`; then sets `pushedAt: serverTime` on the event.
  - `export async function setNotify(store: Store, coachUid: string, linkId: string, body: Record<string, unknown>): Promise<{ notifyWorkouts: boolean; notifyPRs: boolean }>`
    — 404 `notFound` unknown link; 403 `notYourLink` when the caller isn't its coach; 403 `notLinked`
    when ended; 400 `badRequest` unless `workouts` and/or `prs` is a boolean and nothing else is
    given; writes only `notifyWorkouts` / `notifyPRs` (merge).
  - Route `POST /api/coach/links/{linkId}/notify` `{workouts?, prs?}` → 200 with that object; needs
    `coach_access` (Ruling 1: a coach-only route).
  - `index.ts`: `coachLinkPush` (`coachLinks/{id}` `onWrite`), `coachProgramPush`
    (`users/{uid}/coachPrograms/{id}` `onCreate`), `coachWorkoutPush` (`users/{uid}/coachEvents/{id}`
    `onCreate`), each building `PushDeps` from `FirestoreStore(getFirestore())`,
    `{ send: (ms) => getMessaging().sendEach(ms.map(toFcm)) }` mapped to `SendResult[]`, and `Date.now`.

- [ ] **Step 1: Failing tests** in `functions/test/coach_triggers.test.ts` (MemoryStore with
  `profiles/coach1 {name:'Karim'}`, `profiles/client1 {name:'Mona'}`, a token per side, Task 1's `FakeMessenger`):
  - `accept pushes the coach "Mona accepted your invite" with linkId`:
    `assert.deepEqual(sent.map((m) => [m.token, m.data.type, m.data.linkId]), [['coachTok', 'inviteAccepted', 'coach1_client1']])`.
  - `re-accepting an ended link pushes again`; `a scopes.body change pushes nothing`.
  - `the coach ends (endedBy coach1) → the client hears "Coach Karim ended coaching"`;
    `the client's own end (endedBy null) → the coach hears "Mona ended coaching"`.
  - `a pending send pushes programSent with targetId = the send id`; `update: true → programUpdated`;
    `a send whose link ended meanwhile pushes nothing`; `a replaced or accepted send pushes nothing`.
  - `workout event: both switches off → nothing`; `notifyWorkouts → workoutFinished`;
    `notifyPRs and prs 2 → newRecord only` (`sent.length === 1`); `notifyPRs and prs 0, notifyWorkouts off → nothing`;
    `finished 13 h ago → nothing`; `no active link → nothing`; `run twice → one push` (second run sees `pushedAt`).
  - `coach.test.ts`: `end by coach writes endedBy coach1`, `end by client writes endedBy client1`,
    `accept after end clears endedBy`, `notify: sets notifyPRs only`, `notify by the client → 403 notYourLink`,
    `notify on an ended link → 403 notLinked`, `notify {} → 400`, `notify without coach_access → 403 notAllowed`;
    `cleanup.test.ts`: `deleting a coach ends links with endedBy = the coach`.
- [ ] **Step 2: Run** `npm --prefix functions test` — FAIL.
- [ ] **Step 3: Implement** `triggers.ts`, the `links.ts` changes, the route and the three exports.
- [ ] **Step 4: Run** `npm --prefix functions test` and `npm --prefix functions run build` — PASS.
- [ ] **Step 5: Commit** `Coach pushes from triggers; endedBy; notify switches route (coach-3 T2)`.

### Task 3: Rules for tokens, workout events and endedBy

**Files:**
- Modify: `firestore.rules`, `tool/firestore_rules_test/rules.test.mjs`,
  `lib/services/cloud/cloud_data_eraser.dart` (`coachCollections` gains `'pushTokens'`, `'coachEvents'`),
  `test/cloud/cloud_data_eraser_test.dart`

**Interfaces:**
- Produces:
  - `match /users/{userId}/pushTokens/{installId}`: `allow read, delete: if isOwner(userId);`
    `allow create, update: if isOwner(userId) && validPushToken(installId, request.resource.data);`
    — `validPushToken`: id ≤ 64; keys `hasOnly(['token', 'lang', 'platform', 'updatedAt'])`, all
    present; `token` string 1–4096; `lang in ['en', 'ar']`; `platform in ['android', 'ios']`;
    `updatedAt == request.time`.
  - `match /users/{userId}/coachEvents/{sessionId}`: `allow create: if isOwner(userId) && validCoachEvent(sessionId, request.resource.data);`
    `allow delete: if isOwner(userId);` (no read, no update) — keys `hasOnly(['kind', 'finishedAt', 'prs', 'at'])`,
    all present; `kind == 'workoutFinished'`; `finishedAt` int, `notFromTheFuture`; `prs` int 0–100;
    `at == request.time`; id ≤ 128.
  - The coach branch of the generic `users/{userId}/{collection}/{docId}` read stays limited to
    `coachReadable` and `measurements` (neither new collection is in it).

- [ ] **Step 1: Failing rules tests**:
  - `pushTokens: the owner writes a valid one and reads it`; `refused: lang 'fr', an extra key,
    updatedAt not server time, another user's write`; `a linked coach can't read the client's tokens`.
  - `coachEvents: the owner creates one`; `a second write to the same id is refused` (update);
    `prs 101 and kind 'other' refused`; `nobody reads it, the owner neither, the coach neither`;
    `the owner deletes it`.
  - `coachLinks: the client ending cannot set endedBy` (`updateDoc(ref, {status:'ended', endedAt: serverTimestamp(), endedBy:'client1'})` fails).
  - Dart: `eraseUserData deletes pushTokens and coachEvents` (the eraser test's fake documents gain both).
- [ ] **Step 2: Run** `npm --prefix tool/firestore_rules_test run test:emulator` and
  `flutter test test/cloud/cloud_data_eraser_test.dart` — FAIL.
- [ ] **Step 3: Implement** the rules and the eraser lists.
- [ ] **Step 4: Run** both, plus `flutter test test/cloud/firebase_config_test.dart` — PASS.
- [ ] **Step 5: Commit** `Rules: push tokens, workout events, endedBy (coach-3 T3)`.

### Task 4: FCM in the app and the token registrar

**Files:**
- Create: `lib/services/push/push_messaging.dart` (interface, Firebase, fake),
  `lib/services/push/push_tokens.dart` (interface, Firestore, fake), `lib/state/push_registrar.dart`
- Modify: `pubspec.yaml` (`firebase_messaging`, exact), `docs/plan/decisions.md`,
  `lib/main.dart` (build and provide; `appProviders` gains `PushMessaging? push`, `PushTokens? pushTokens`),
  `test/support/harness.dart` (`pumpApp` passes both, fakes by default),
  `android/app/src/main/AndroidManifest.xml` (meta-data `firebase_messaging_auto_init_enabled` false,
  `com.google.firebase.messaging.default_notification_channel_id` `coach`,
  `com.google.firebase.messaging.default_notification_icon` `@drawable/ic_stat_rest`),
  `ios/Runner/Info.plist` (`FirebaseMessagingAutoInitEnabled` false; `UIBackgroundModes` gains
  `remote-notification`), `ios/Runner/Runner.entitlements` (`aps-environment` `development`), Arabic catalog
- Test: `test/state/push_registrar_test.dart`, `test/services/push/push_messaging_test.dart`

**Interfaces:**
- Consumes: `AccountController` (`user?.uid`, `status`), `CoachGate.enabled`, `SettingsController`
  (notifies on language change; `L10n.isArabic`), `SyncController.installId`, `Backoff`.
- Produces:
  - `enum PushPermission { granted, denied, notAsked }`
  - `class PushPayload { final String type, linkId, targetId; final String? title, body; static PushPayload? fromData(Map<String, Object?> data, {String? title, String? body}); }`
    — null unless `type` and `linkId` are non-empty strings; a missing `targetId` is `''`.
  - `abstract interface class PushMessaging { Future<void> enable(); Future<String?> token(); Stream<String> get tokenRefresh; Future<void> deleteToken(); Future<PushPermission> permission(); Future<PushPermission> requestPermission(); Stream<PushPayload> get foreground; Stream<PushPayload> get opened; Future<PushPayload?> initial(); Future<void> nameChannel({required String name, required String description}); }`
    — `FirebasePushMessaging`: `enable` turns auto-init on and sets iOS foreground presentation
    to none; `token` is null while iOS has no APNs token yet; `nameChannel` creates or renames the
    Android channel `coach` (importance high) through `flutter_local_notifications`.
  - `class FakePushMessaging implements PushMessaging` — settable `String? nextToken`,
    `PushPermission state`, `bool askable`; `void receive(PushPayload p)` (foreground),
    `void tap(PushPayload p)` (opened), `PushPayload? launchedWith` (initial); `List<String> log`
    (`enable`, `deleteToken`, `requestPermission`, `nameChannel Coach`).
  - `class PushTokenEntry { final String token, lang, platform; }`;
    `abstract interface class PushTokens { Future<void> put(String uid, String installId, PushTokenEntry entry); Future<void> delete(String uid, String installId); }`
    with `FirestorePushTokens` (`set` with `updatedAt: serverTimestamp()`, 15 s timeout) and
    `FakePushTokens` (`Map<String, Map<String, PushTokenEntry>> byUid`, refuses what Task 3's rule refuses).
  - `class PushRegistrar { PushRegistrar({required AccountController account, required CoachGate gate, required SettingsController settings, required PushMessaging messaging, required PushTokens tokens, required String? installId, required String platform}); Future<void> get settled; void dispose(); }`
    — while signed in **and** the gate is on: `enable()`, `nameChannel(tr('Coach'), tr('Messages from your coach or your clients'))`,
    then `put` the token with `lang` `'ar'`/`'en'`; again on `tokenRefresh` and on a language change
    (channel renamed too); a null token or a failed write retries with `Backoff`. On sign-out or the
    gate going off: `deleteToken()`, and `tokens.delete` first when still signed in. `settled`
    completes when the current work is done (tests). `main.dart` builds it only on Android and iOS
    (`platform` `'android'` / `'ios'`); tests pass `'android'`.

- [ ] **Step 1: Failing tests**:
  - payload: `fromData` of `{type:'programSent', linkId:'c_u', targetId:'p1'}` keeps them;
    `without linkId → null`; `targetId missing → ''`.
  - registrar (fakes): `gate off: nothing written, no enable` (`expect(messaging.log, isEmpty)`);
    `gate on: writes {token, lang:'en', platform}` (`expect(tokens.byUid['u1']!['install1']!.token, 'tok1')`);
    `switching to Arabic rewrites lang 'ar' and renames the channel`; `a refreshed token replaces the old`;
    `sign-out deletes the FCM token` (`expect(messaging.log, contains('deleteToken'))`);
    `gate off while signed in deletes the document and the token`; `a null token retries after the backoff`
    (fake clock); `no install id: nothing written`.
- [ ] **Step 2: Run** `flutter test test/state/push_registrar_test.dart test/services/push/push_messaging_test.dart` — FAIL.
- [ ] **Step 3: Implement**; add `firebase_messaging` pinned exactly (check its Firebase iOS SDK
  against `firebase_remote_config 6.7.0`'s in the pub cache before choosing) and the
  `decisions.md` entry (why this package, auto-init off, no background handler, the SDK pin).
  Provide `PushRegistrar` in `appProviders` after `CoachGate` and `SyncController`.
- [ ] **Step 4: Run** the two files, `flutter test test/l10n` and `flutter build ios --no-codesign --debug`
  (compiles with the new pod) — PASS.
- [ ] **Step 5: Commit** `FCM tokens per phone and language while Coach is on (coach-3 T4)`.

### Task 5: Asking for notifications at the right moment

**Files:**
- Create: `lib/services/push/push_permission_ask.dart`, `lib/widgets/push_off_line.dart`
- Modify: `lib/screens/coach/accept_coach_screen.dart` (ask after a successful accept),
  `lib/screens/coach/invite_sheet.dart` (ask when it first opens), `lib/screens/coach/my_coach_screen.dart`
  and `lib/screens/coach/clients_screen.dart` (the off line), `lib/main.dart` (provide), Arabic catalog
- Test: `test/services/push/push_permission_ask_test.dart`, `test/widgets/push_off_line_test.dart`

**Interfaces:**
- Consumes: `PushMessaging.permission/requestPermission` (Task 4), `RestAlerts.openNotificationSettings`.
- Produces:
  - `class PushPermissionAsk { PushPermissionAsk(SharedPreferences prefs, PushMessaging messaging); Future<PushPermission> askOnce(); }`
    — shows the OS prompt only when `permission()` is `notAsked` and `push.permissionAsked` isn't
    set (set before asking); otherwise returns the current state.
  - `class PushOffLine extends StatelessWidget { const PushOffLine({required String text}); }`
    — nothing unless `permission()` is `denied` (re-read on app resume); then the text and **Turn on**.
  - Copy: My Coach "Notifications are off for AGAIN, so you won't hear when your coach sends you
    something."; Clients "Notifications are off for AGAIN, so you won't hear when a client accepts
    or finishes a workout."; button "Turn on".

- [ ] **Step 1: Failing tests**: `askOnce asks when never asked` (`expect(messaging.log, ['requestPermission'])`);
  `askOnce never asks twice`; `already granted: no prompt`; `accepting an invite asks once`
  (accept screen with `FakeCoachApi`); `opening the invite sheet asks once, the second time not`;
  `PushOffLine hidden when granted, shown with Turn on when denied`;
  `Arabic at text scale 2.0 on 320×568: the line wraps and Turn on stays reachable`.
- [ ] **Step 2: Run** the two test files and `flutter test test/screens/coach` — FAIL.
- [ ] **Step 3: Implement**.
- [ ] **Step 4: Run** — PASS, plus `flutter test test/l10n`.
- [ ] **Step 5: Commit** `Ask for notifications after accepting or inviting; off line (coach-3 T5)`.

### Task 6: Routes that wait for the coach switch, the workout route, the Home tab

**Files:**
- Create: `lib/state/shell_tabs.dart`
- Modify: `lib/state/coach_gate.dart` (`settled`), `lib/widgets/route_guard.dart` (a checking
  state), `lib/app_routes.dart` (`coachWorkout = '/coach/workout'`, table row), `lib/screens/main_shell.dart`
  (listens to `ShellTabs`), `lib/screens/coach/coach_program_screen.dart` (Home after a start),
  `lib/main.dart` (provide `ShellTabs`), `test/support/harness.dart`
- Test: `test/state/coach_gate_test.dart`, `test/widgets/route_guard_test.dart`,
  `test/screens/coach/coach_program_screen_test.dart`, `test/screens/coach/client_workout_route_test.dart`,
  `test/state/shell_tabs_test.dart`

**Interfaces:**
- Consumes: `ClientLinkGate`, `ClientWorkoutScreen(clientUid:, sessionId:)` (plan 2), `AppTab`.
- Produces:
  - `CoachGate.settled` (`bool`): false from an account change until that account's first check
    finishes (either way); true while signed out; a resume re-check keeps it true (Ruling 3).
  - `RouteGuard` with `RouteNeed.coach`: `!gate.settled` → a centred progress indicator (no pop);
    settled and off → pops as before.
  - `AppRoutes.coachWorkout` `{'linkId': String, 'sessionId': String}`: guarded
    `{signedIn, backupOn, coach}` around `ClientLinkGate(linkId, builder: (_, c) => ClientWorkoutScreen(clientUid: c.link.clientUid, sessionId: sessionId))`;
    `Future<void> openClientWorkout(BuildContext context, String linkId, String sessionId)`.
  - `class ShellTabs extends ChangeNotifier { void show(AppTab tab); AppTab? take(); }` — the shell
    selects `take()` when notified and on first build.
  - `CoachProgramScreen`: after a start, `context.read<ShellTabs>().show(AppTab.home)` before the
    pop to the first route, so the snack shows on Home whatever tab was open.

- [ ] **Step 1: Failing tests**: gate `settled false while the first check runs, true after it fails`;
  guard `coach need while checking shows progress, then the child once on` and `… then pops once off`;
  shell tabs `the shell selects the tab asked for, once` (`show(AppTab.home)` from Routines → Home; a second `take()` is null);
  route `coachWorkout opens the workout for an active link`, `an ended link lands on Clients with
  "You no longer coach this client."`; program screen `started from the Routines tab lands on Home with the snack`
  (`expect(find.byType(HomeScreen), findsOneWidget)`).
- [ ] **Step 2: Run** the five test files — FAIL.
- [ ] **Step 3: Implement**.
- [ ] **Step 4: Run** — PASS, plus `flutter test test/screens/home_screen_test.dart test/screens/coach`.
- [ ] **Step 5: Commit** `Guard waits for the coach switch; workout route; Home after a start (coach-3 T6)`.

### Task 7: Banners and tap routing

**Files:**
- Create: `lib/services/push/push_route.dart`, `lib/widgets/push_links.dart`
- Modify: `lib/app.dart` (`AppGate` wraps its child in `PushLinks` inside `LiveActivityLinks`), Arabic catalog
- Test: `test/services/push/push_route_test.dart`, `test/widgets/push_links_test.dart`

**Interfaces:**
- Consumes: `PushMessaging.foreground/opened/initial`, `PushPayload` (Task 4); `CoachGate.settled/enabled`,
  `coachWorkout`, `openClientWorkout` (Task 6); `MyCoach` provider; `AccountController`.
- Produces:
  - `enum PushNotice { signedOut, ended, otherAccount }`
  - `class PushRoute { final List<(String, Map<String, Object?>)> pages; final PushNotice? notice; }`
  - `PushRoute? pushRoute(PushPayload p, {required String? uid, required MyCoach me})` — `linkId`
    splits at its `_` into coach and client uids; unknown `type` → null. Table:

| Case | Pages | Notice |
|---|---|---|
| `uid == null` | `myCoach` | `signedOut` |
| `uid` is neither side | `myCoach` | `otherAccount` |
| coach, `inviteAccepted` | `coachClient {linkId}` | — |
| coach, `workoutFinished` / `newRecord` | `coachClient {linkId}`, `coachWorkout {linkId, sessionId: targetId}` | — |
| coach, `linkEndedByClient` | `clients` | — |
| client, `linkEndedByCoach` | `myCoach` | — |
| client, other types, `me` not `HasCoach` with this `linkId` | `myCoach` | `ended` |
| client, `programSent` / `programUpdated` | `coachProgram {id: targetId}` | — |

  - `class PushLinks extends StatefulWidget { const PushLinks({required Widget child}); }` — taps
    (`opened`, and `initial()` once) wait until `gate.settled` and `MyCoach` isn't loading (at most
    10 s, then go with what is known); gate off → dropped; then `pushNamed` each page in order over
    whatever shows and the notice as a snack: `signedOut` "Sign in to see this.", `ended` "That
    coaching has ended.", `otherAccount` "That notification was for another account.". Foreground
    messages while the gate is on: a `SnackBar` (6 s) with the title, the body under it, and
    **Open**, which routes as a tap.

- [ ] **Step 1: Failing tests**: route — one test per table row, e.g.
  `expect(pushRoute(p('newRecord', 'c1_u1', 's9'), uid: 'c1', me: const NoCoach())!.pages, [(AppRoutes.coachClient, {'linkId': 'c1_u1'}), (AppRoutes.coachWorkout, {'linkId': 'c1_u1', 'sessionId': 's9'})])`;
  `unknown type → null`. Widget (`pumpApp`, `FakePushMessaging`, `FakeCoachLinks`):
  `a tap opens the program preview`; `a cold-start tap (launchedWith) waits for the gate and opens the
  client page`; `a tap for an ended link shows Coach with "That coaching has ended."`; `gate off: a
  tap does nothing`; `a foreground message shows the banner; Open routes it`; `a banner during a
  workout: Open pushes over it and Back returns to the workout`; `Arabic at text scale 2.0 on
  320×568: the banner's Open is reachable`.
- [ ] **Step 2: Run** `flutter test test/services/push/push_route_test.dart test/widgets/push_links_test.dart` — FAIL.
- [ ] **Step 3: Implement**.
- [ ] **Step 4: Run** — PASS, plus `flutter test test/l10n`.
- [ ] **Step 5: Commit** `Push banners in the app and taps to the right screen (coach-3 T7)`.

### Task 8: Invite app links

**Files:**
- Create: `lib/services/app_links.dart`, `lib/widgets/invite_links.dart`,
  `docs/site/app-links/apple-app-site-association.json`, `docs/site/app-links/assetlinks.json`,
  `test/cloud/app_links_config_test.dart`, `test/widgets/invite_links_test.dart`
- Modify: `ios/Runner/AppDelegate.swift` (an `AppLinkChannel` class beside `OpenFileChannel`, created
  in `didFinishLaunching`), `ios/Runner/SceneDelegate.swift` (`connectionOptions.userActivities`
  and `scene(_:continue:)` hand `NSUserActivityTypeBrowsingWeb` URLs to it),
  `ios/Runner/Runner.entitlements` (`com.apple.developer.associated-domains` `applinks:againgym.web.app`),
  `android/app/src/main/kotlin/com/csen1114/workout_tracker/MainActivity.kt` (a private `AppLinkChannel`; `onCreate` and
  `onNewIntent` give it the intent before `OpenFileChannel`, which now ignores `http`/`https`),
  `android/app/src/main/AndroidManifest.xml` (on `MainActivity`: `<intent-filter android:autoVerify="true">`
  VIEW, DEFAULT, BROWSABLE, `scheme https`, `host againgym.web.app`, `pathPrefix /c/`),
  `firebase.json` (both sites: `"appAssociation": "NONE"`, rewrites and `Content-Type: application/json` headers below),
  `lib/app.dart` (`InviteLinks` beside `PushLinks`), `lib/main.dart`, `test/support/harness.dart`, Arabic catalog

**Interfaces:**
- Consumes: `CoachApi.codeFrom` (plan 1), `AppRoutes.acceptCoach`, `CoachGate.settled/enabled` (Task 6).
- Produces:
  - Channel `workout_tracker/app_links`: Dart calls `takeLink` (the launch URL or null, once);
    native calls `link` with each later URL string. Only `https://againgym.web.app/c/…` is forwarded.
  - `abstract interface class AppLinkSource { Stream<Uri> get links; Future<Uri?> takeInitial(); }`
    with `MethodChannelAppLinks` and `FakeAppLinks` (`void open(Uri)`, `Uri? initial`).
  - `class InviteLinks extends StatefulWidget { const InviteLinks({required Widget child}); }` —
    `codeFrom` null → ignored; signed out → `pushNamed(acceptCoach, {'code': code})` (the guard asks
    to sign in); signed in, gate settled and off → snack "Coach invites aren't open for this account
    yet."; on → `pushNamed(acceptCoach, {'code': code})`.
  - `apple-app-site-association.json`: `{"applinks":{"details":[{"appIDs":["7CSS4WLJ7Y.com.againgym.app"],"components":[{"/":"/c/*"}]}]}}`.
  - `assetlinks.json`: one statement, `delegate_permission/common.handle_all_urls`, `android_app`,
    `com.againgym.app`, `sha256_cert_fingerprints` `[]` until the owner adds them (Task 11 STOP).
  - `firebase.json` rewrites (before `/c/**`): `/.well-known/apple-app-site-association` and
    `/apple-app-site-association` → `/app-links/apple-app-site-association.json`;
    `/.well-known/assetlinks.json` → `/app-links/assetlinks.json`.

- [ ] **Step 1: Failing tests**:
  - config (`app_links_config_test.dart`, reading the files as `firebase_config_test.dart` does):
    `AASA appIDs are the pbxproj DEVELOPMENT_TEAM + AppIdentity's bundle id`; `AASA covers /c/* only`;
    `assetlinks names build.gradle's applicationId and every fingerprint matches ^([0-9A-F]{2}:){31}[0-9A-F]{2}$`;
    `both hosting sites rewrite the three paths, set appAssociation NONE and serve them as JSON`;
    `the entitlements list applinks:againgym.web.app and aps-environment`;
    `the manifest's MainActivity has an autoVerify filter for https://againgym.web.app/c/`.
  - widget (`FakeAppLinks`): `a launch link opens the accept screen with the code` (`find.text('K7Q2-MPX4')`);
    `a link while running opens it over the tabs`; `signed out: the guard's Sign in`; `gate off:
    "Coach invites aren't open for this account yet."`; `https://example.com/c/ABCD2345 is ignored`.
- [ ] **Step 2: Run** `flutter test test/cloud/app_links_config_test.dart test/widgets/invite_links_test.dart` — FAIL.
- [ ] **Step 3: Implement** (Swift and Kotlin in the existing files, so the Xcode project needs no new file).
- [ ] **Step 4: Run** — PASS; `flutter build apk --debug` and `flutter build ios --no-codesign --debug` compile.
- [ ] **Step 5: Commit** `Invite links open the app: Universal Links and App Links (coach-3 T8)`.

### Task 9: The coach's notify switches

**Files:**
- Modify: `lib/models/coach_link.dart` (`notifyWorkouts`, `notifyPRs`, default false),
  `lib/services/cloud/coach_api.dart` (`setNotify`), `lib/services/cloud/coach_links.dart`
  (`FakeCoachApi.setNotify`, `FakeCoachLinks` keeps the two fields), `lib/state/coach_controller.dart`,
  `lib/screens/coach/client_plan_tab.dart` (a "Notify me" section), Arabic catalog
- Test: `test/cloud/coach_api_test.dart`, `test/state/coach_controller_test.dart`, `test/screens/coach/client_plan_test.dart`

**Interfaces:**
- Consumes: Task 2's route and codes; `ClientSummary.link`, `messageFor`.
- Produces:
  - `CoachApi.setNotify(String linkId, {bool? workouts, bool? prs}) → Future<({bool workouts, bool prs})>`
    (`POST /api/coach/links/{id}/notify`; `notYourLink`, `notLinked`, `offline` as mapped today).
  - `FakeCoachApi.setNotify` applies to its `FakeCoachLinks` with Task 2's checks and records
    `List<(String linkId, bool? workouts, bool? prs)> notify`.
  - `CoachController.setNotify(String linkId, {bool? workouts, bool? prs}) → Future<bool>`.
  - Plan tab, last: "Notify me" with two switches, "When {0} finishes a workout" and "When {0} sets
    a personal record", each showing the link's live value, the tapped value while its call runs,
    and back with `messageFor(error)` on failure; with `PushOffLine` (Task 5) under them.

- [ ] **Step 1: Failing tests**: API `setNotify posts {prs:true} and parses the answer`; controller
  `offline → false with offline`; plan tab `both switches start off`, `turning on PRs calls setNotify(prs: true) and stays on`
  (`expect(api.notify.single, ('l1', null, true))`), `a failure turns it back with the offline line`,
  `the link changing elsewhere moves the switch`, `Arabic at text scale 2.0: both switches reachable`.
- [ ] **Step 2: Run** the three test files — FAIL.
- [ ] **Step 3: Implement**.
- [ ] **Step 4: Run** — PASS, plus `flutter test test/l10n`.
- [ ] **Step 5: Commit** `Coach turns on workout and PR pushes per client (coach-3 T9)`.

### Task 10: The client's finished-workout event

**Files:**
- Create: `lib/services/cloud/coach_events.dart` (interface, Firestore, fake), `lib/state/coach_workout_events.dart`
- Modify: `lib/main.dart` (`Provider<WorkoutHooks>` wraps `sync.workoutHooks` in `CoachEventHooks`;
  `appProviders` gains `CoachEvents? coachEvents`), `test/support/harness.dart`
- Test: `test/state/coach_workout_events_test.dart`

**Interfaces:**
- Consumes: `WorkoutHooks`, `SyncController` (`isSyncing`, `pending`, `lastSyncedAt`, notifies),
  `HistoryStore` (`sessions`, `setsBySession`), `WorkoutSummary.recordsOf`, `LibraryStore.find`
  (assisted tracking, as the summary passes it), `CoachLinks.coachOf`, `CoachGate`, `AccountController`.
- Produces:
  - `abstract interface class CoachEvents { Future<void> workoutFinished(String uid, String sessionId, {required int finishedAtMs, required int prs}); }`
    — Firestore: `users/{uid}/coachEvents/{sessionId}` `{kind:'workoutFinished', finishedAt, prs, at: serverTimestamp()}`,
    15 s timeout; a `permission-denied` (already written) counts as done. `FakeCoachEvents` records
    `List<({String uid, String sessionId, int prs})> written` and refuses a second write of an id.
  - `class CoachWorkoutEvents { CoachWorkoutEvents({required SharedPreferences prefs, required AccountController account, required CoachGate gate, required SyncController sync, required HistoryStore history, required LibraryStore library, required CoachLinks links, required CoachEvents events}); Future<void> finished(String sessionId); Future<void> get idle; void dispose(); }`
    — `finished`: only while the gate is on, appends `{sessionId, finishedAt}` to
    `coach.events.pending` (this phone's own key, like `coach.sent.<linkId>`; at most 20, oldest dropped).
    On each sync notification with `!isSyncing && pending == 0` and `lastSyncedAt` not before an
    entry's `finishedAt`: entries older than 12 h are dropped; otherwise, if `links.coachOf(uid).first`
    (15 s) is an active link, `prs` = `WorkoutSummary.recordsOf(session, sets, earlier finished sessions, history.setsBySession, isAssisted: …).length`
    and `events.workoutFinished(...)`; the entry is removed after a write or when there is no coach;
    a failure keeps it for the next run.
  - `class CoachEventHooks implements WorkoutHooks { CoachEventHooks(WorkoutHooks inner, CoachWorkoutEvents events); }`
    — delegates everything; `finished` awaits `inner.finished` then `events.finished`.

- [ ] **Step 1: Failing tests** (fakes, a `FakeSyncRemote`-backed `SyncController` from the harness):
  - `no coach: nothing kept, nothing written` (gate off).
  - `a finished workout is written after the sync that uploads it, with its PR count`:
    seed a 100 kg × 5 history, finish 105 kg × 5 → after sync `expect(events.written.single.prs, 1)`.
  - `nothing written while the sync still has pending writes`.
  - `offline finish, online 2 h later: written once`; `13 h later: dropped, nothing written`.
  - `the link ended before the sync: dropped`; `a failed write is retried at the next sync`;
    `the same session never twice` (`events.written.length == 1` after two syncs).
- [ ] **Step 2: Run** `flutter test test/state/coach_workout_events_test.dart` — FAIL.
- [ ] **Step 3: Implement**.
- [ ] **Step 4: Run** — PASS, plus `flutter test test/state/sync_controller_test.dart test/screens/core_loop_test.dart` (hooks unchanged in behaviour).
- [ ] **Step 5: Commit** `Client phone reports a finished workout and its PRs to the coach (coach-3 T10)`.

### Task 11: Two accounts with pushes, and the manual steps

**Files:**
- Create: `test/support/fake_push_server.dart`
- Modify: `test/coach/two_accounts_flow_test.dart` (a third `testWidgets`), `docs/plan/manual-steps.md`
  (a "Coach notifications and invite links (plan 3, 5 Nov)" section)
- Test: `test/support/fake_push_server_test.dart`

**Interfaces:**
- Consumes: everything above with fakes; the first two tests' `_Server` (one `FakeSyncRemote`,
  `FakeCoachLinks`, `FakePublicProfiles`, `FakeCoachPrograms`, `FakeCoachApi`), plus one
  `FakePushMessaging` and `FakePushTokens` per phone and one `FakeCoachEvents`.
- Produces: `class FakePushServer { FakePushServer({required FakeCoachLinks links, required FakeCoachPrograms programs, required FakeCoachEvents events, required FakePublicProfiles profiles, required FakePushTokens tokens, required Map<String, FakePushMessaging> phones}); }`
  — the Dart mirror of Task 2's decisions in English copy only (who is told, which type, the
  12 h window, one push per workout), delivering to the recipient phone's `receive` (foreground; the default)
  or `tap` (when the test says the app is in the background); its test checks the seven kinds against Task 1's English table.

- [ ] **Step 1: Write the test** `pushes reach the other phone and open the right screen`: link the
  accounts (client accepts → the coach's banner "Mona accepted your invite" → Open → Mona's page);
  coach turns on PR pushes on Plan; coach sends a program → the client's push is tapped (`tap`) →
  the preview → Start → Home tab with "… is your plan."; the client trains 105 kg × 5 over a 100 kg
  history, finishes, syncs → the coach's phone receives `newRecord` → tap → Mona's page with the
  workout over it, its set shown; Mona ends coaching → the coach's banner "Mona ended coaching" →
  Open → Clients without her.
- [ ] **Step 2: Run** `flutter test test/coach/two_accounts_flow_test.dart test/support/fake_push_server_test.dart` — PASS (fix what fails).
- [ ] **Step 3: Manual steps** (the section, owner STOPs first, each a checkbox):
  1. **STOP, Apple Developer:** on App ID `com.againgym.app` (team `7CSS4WLJ7Y`) turn on **Push
     Notifications** and **Associated Domains**; let Xcode's automatic signing regenerate the profiles
     (or regenerate them by hand), for Runner only.
  2. **STOP, APNs key:** Apple Developer › Keys › new key with Apple Push Notifications service
     (.p8); Firebase console › Project settings › Cloud Messaging › Apple app configuration › upload
     it with its Key ID and Team ID `7CSS4WLJ7Y` (development and production share it).
  3. **STOP, Android fingerprints:** Play Console › Test and release › App integrity › App signing:
     copy the **app signing key** SHA-256 and the **upload key** SHA-256 into
     `docs/site/app-links/assetlinks.json` (`AA:BB:…` upper case), run
     `flutter test test/cloud/app_links_config_test.dart`, commit. For a debug build on a test
     phone, also add `keytool -list -v -keystore ~/.android/debug.keystore -alias androiddebugkey -storepass android`'s SHA-256 (remove before release).
  4. Check the Firebase Cloud Messaging API (V1) is enabled (Google Cloud console › APIs › Firebase
     Cloud Messaging API) for `workout-tracker-csen1114`.
  5. Deploy: `firebase deploy --only functions:coach,functions:deleteUserData,functions:coachLinkPush,functions:coachProgramPush,functions:coachWorkoutPush -P workout-tracker-csen1114`,
     then `firebase deploy --only firestore:rules,hosting -P workout-tracker-csen1114`.
  6. Check hosting: `curl -sI https://againgym.web.app/.well-known/apple-app-site-association`
     answers 200 with `content-type: application/json` and no redirect; the same for
     `/.well-known/assetlinks.json`; Apple's CDN copy
     `https://app-site-association.cdn-apple.com/a/v1/againgym.web.app` shows `/c/*` (it can take a
     day); `https://digitalassetlinks.googleapis.com/v1/statements:list?source.web.site=https://againgym.web.app&relation=delegate_permission/common.handle_all_urls`
     lists `com.againgym.app`.
  7. Two phones (coach A, client B, both on `coach_access`), each in foreground, background and
     closed (swiped away): B accepts → A's push; A sends a program → B's push opens the preview;
     A turns on PR pushes, B finishes a workout with a PR → one push on A that opens the workout;
     B ends coaching → A's push opens Clients. Also: the permission prompt shows after accept (B)
     and on the first invite (A), not at launch; B's phone in Arabic gets Arabic copy; airplane mode
     on B during the workout, then online: one push, after the sync.
  8. Invite links: on Android `adb shell pm get-app-links com.againgym.app` shows
     `againgym.web.app: verified`; a link tapped in WhatsApp or Notes opens the accept screen with
     the code on both platforms (installed), and the web page (not installed).
- [ ] **Step 4: Run the whole suite**: `flutter analyze`, `flutter test`, `npm --prefix functions test`,
  `npm --prefix tool/firestore_rules_test run test:emulator` — all PASS.
- [ ] **Step 5: Commit** `Coach notifications: two-account flow with pushes and manual steps (coach-3 T11)`.

**Owner STOP after this plan:** steps 1–6 of the manual section, then the two-phone check (7–8)
before plan 4.

## Spec conflicts and gaps this plan settles

- §8 "registers its token in `users/{uid}/devices/{id}` (the existing registry)": the registry is
  replaced whole daily and its rule needs `lastSeenAt == request.time`; tokens get their own
  owner-only `pushTokens/{installId}` (still never readable by a coach, §11).
- §8 "when the account is a coach or is coached": a coach without clients must hear the first
  accept; registration follows `CoachGate` instead.
- §8/§12 "triggers that push on … workout finished/PR": the server can't know a PR without the
  client's history and the app's rules; the client's phone sends `coachEvents/{sessionId}` with its
  PR count, and the trigger is on that document.
- §8 "Tapping … into an ended link opens Settings › Account › Coach": right for the client; the coach
  side lands on Clients (plan 2's `ClientLinkGate`), the coach's own coaching home.
- §8 "Payloads carry only ids": the notification text carries names and the program name, as §3's
  own example; no workout content.
- §9's route list has no coach workout route; `/coach/workout` is added for workout and PR taps.
- §11's `coachLinks` doesn't say who ended a link; `endedBy` is added so the right side is told.
- The spec never says where the recipient's language is known on the server: the token document's `lang`.
- §14 hides Coach without the switch; an invite link tapped on such an account says invites aren't
  open for it rather than doing nothing.
