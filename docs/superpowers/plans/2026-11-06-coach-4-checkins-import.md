# Coach 4: Check-ins, shared photos and AI plan import Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The coach asks a client for a check-in (any of InBody, front/side/back photos, weight, a
note), now or on a weekly repeat in the client's time zone; the client hears it, answers from one
screen and the coach hears that and opens it beside the previous one. Every check-in photo is an
ordinary progress photo, shared with the coach one photo at a time from the one gallery, and
unshared at any time or when the link ends. And the coach imports a trainer's PDF plan with AI into
the program editor as a draft to check before sending.

**Architecture:** Requests are written by the `coach` REST function into
`users/{client}/checkinRequests/{id}` (function-written, read live like plan 2's `coachPrograms`);
a weekly repeat lives on the link (`coachLinks.checkinRepeat`, `checkinNextAt`) and a scheduled
function turns due repeats into requests and sends the 2-day reminder. Answers are the client's own
data: a new SQLite table `checkins` (schema v9) synced to `users/{client}/checkins/{id}` by the
normal engine. Shared photos are the existing photo records (`users/{client}/photos/{id}`) gaining
`sharedWithLink`, with a 1600 px JPEG at the existing Storage path when photo backup is off;
rules read the record for the coach, Storage rules read it cross-service. Pushes are triggers built
like plan 3's (claims, 12 h window, en/ar copy in `push.ts`). The PDF import is a separate HTTPS
function `coachImport` behind a `PlanReader` interface (Gemini through its REST API), which
validates the model's answer with the same `parseProgram` the send route uses.

**Tech Stack:** Flutter, Provider, sqflite (schema v9), Firebase Auth/Firestore/Storage, Cloud
Functions v1 Firestore triggers, v2 HTTPS and v2 scheduler (TypeScript, `node --test`), Gemini
REST (`fetch`, no SDK), `pdf-lib` (new, functions), `image` (transitive today, made direct),
`@firebase/rules-unit-testing`.

**Spec:** `docs/superpowers/specs/2026-11-03-coach-client-design.md` (§6 check-ins and photos, not
comments or videos; §7 import; §8 rows for check-ins and photos; §9 routes `/checkin`,
`/coach/checkin`; §10 import allowance; §11; §12; §13; §14 steps 6–7; §15; "Changed in plan 3").
Plans 1–3 (what exists): `docs/superpowers/plans/2026-11-03-coach-1-foundation.md`,
`2026-11-04-coach-2-programs-progress.md`, `2026-11-05-coach-3-notifications.md`; their rulings
(`.superpowers/sdd/2026-11-03-coach-1-foundation/progress.md` Rulings 1–11,
`.superpowers/sdd/2026-11-04-coach-2-programs-progress/rulings.md` P1–P26,
`.superpowers/sdd/2026-11-05-coach-3-notifications/rulings.md` Q1–Q17) bind here. This is plan 4 of 5:

| Plan | Spec steps (§14) |
|---|---|
| 1 Foundation (done) | 1 profile; 2 linking, rules, streams, guard; the switch |
| 2 Programs and live progress (done) | 3 send program; 4 coach home and client page |
| 3 Notifications (done) | 5 FCM, tap routing, invite app links |
| **4 Check-ins, photos, AI import** (this) | 6 check-ins and shared photos; 7 PDF import |
| 5 Threads and coach tools | 8 comments and videos; 9 nutrition, paid-until, flags |

Out of scope: comments on a check-in, form-check videos (plan 5), the "check-in not answered in 3
days" flag on Clients (plan 5; this plan stores what it needs: `checkinRemindAt`), the Coach plan's
tiers (plan 10: every coach gets Pro Coach's 100 imports a month, §14).

## Decisions (each marked "my call" where the spec leaves it open)

- **No AI provider exists in the app to reuse** (ruling, spec "Decided later"): Plan with AI is a
  prompt the lifter copies into any chat AI (`ai_routine_prompt.dart`), and the MCP server is
  called *by* an outside AI; nothing calls a model. The plumbing reused is the RevenueCat one: a
  `defineSecret` key and plain `fetch` from the function. The provider is the spec's starting
  choice, **Gemini Flash**, which reads PDFs natively (scanned and Arabic included) as
  `inline_data` `application/pdf`. The model id is a parameter (`IMPORT_MODEL`), set by the owner
  after the PDF test; switching provider is one `PlanReader` class (spec §7).
- **PDFs up to 14 MB, not 15** (my call): Gemini's inline request limit is 20 MB and base64 adds a
  third; 14 MB is the largest that fits with the prompt, with no Files API round trip. 20 pages,
  counted on the server with `pdf-lib` before any model call.
- **`coachImport` is its own function** (my call): 1 GiB, 120 s, the Gemini secret only there; Hosting
  rewrites `/api/coach/import` to it ahead of `/api/coach/**`. Hosting cuts a rewritten request at
  60 s, so the model call has a 50 s deadline (`importTimedOut`) and the app waits 65 s.
- **The prompt is a TypeScript twin of the app's** (my call): `import_prompt.ts` carries
  `AiRoutinePrompt`'s format rules verbatim (a Dart test reads the `.ts` file and checks every rule
  line), names the whole bundled library by muscle (an API call has room for it) and asks for one
  JSON object `{name, daysPerWeek, days}` or `{"plan": false}`. Validation is the send route's
  `parseProgram` (the server twin of `SharedRoutine.fromJson`); the app then reads the days with
  `SharedRoutine.fromJson` itself.
- **Allowance by month key** (my call): `coaches/{uid}.usage {imports, month: 'YYYY-MM' UTC}`; a new
  month starts at 0, so no reset job. 100 a month until plan 10. A failed import counts nothing.
- **`checkinRequests` is not a synced collection** (ruling, spec §11 lists it): only the function
  writes it and the client reads it live (plan 2's `coachPrograms` pattern); a SQLite copy would be
  a second writer's data in the client's tables. **`checkins` is synced** (SQLite v9, the normal
  engine), as §6 says.
- **A check-in carries its link and its values** (my call): `linkId` (the coach reads only his own
  link's, like P19), `weightKg` and `inbody` (kind → value) copied from the measurements it saved,
  so the coach sees what was sent without `scopes.body`. Sending weight or InBody needs the body
  data cloud consent, turned on from the check-in screen with the accept screen's line (the client
  is sending body data to the cloud).
- **One repeat per link, stored on the link** (my call): `checkinRepeat {parts, weekday 1–7 (Mon =
  1), minute 0–1439, tz}`, `checkinNextAt` (ms). The scheduler (every 15 min) queries
  `checkinNextAt <= now`; a due time more than 12 h past is skipped (the push would be stale), not
  sent late. The open request and its reminder time sit on the link too (`checkinOpen`,
  `checkinRemindAt = createdAt + 2 days`). The `Store` query gains a `<=` filter for this.
- **The client's time zone is `profiles/{uid}.tz`** (my call), mirrored by `AccountName` like the
  unit (IANA id from `flutter_timezone`); without it, the coach's phone's zone sent with the request.
- **"Ask now" replaces the link's open request** (my call), like a newer program send; at most 5
  requests a link a UTC day (429 `tooManyCheckins`).
- **Pushes** (new `PushKind`s): `checkinRequested` (each request, repeats included),
  `checkinReminder` (§8's 2-day row; the same scheduler), `checkinSubmitted`, `photosShared` (§6's
  "Mona shared 3 photos"; a phone-written `coachEvents` doc `{kind:'photosShared', photoIds, at}`,
  verified against the records, at most 10 a link a day). No switch for any of them (§8 has none).
  A check-in's own photos push nothing extra.
- **A link that ends unshares on the server** (my call): link ids repeat on a re-link
  (`{coach}_{client}`), so the `coachLinks` trigger clears `sharedWithLink` (backup on: a stamped
  record write as `deviceId: 'coach'`) or deletes the image and record (backup off), and clears the
  link's check-in fields. The client's phone clears its own marks when its link changes.
- **Photo backup off keeps shared photos** (my call): its purge skips records with
  `sharedWithLink`; sharing uploads a 1600 px JPEG only when the photo isn't already backed up.
  Unshare hard-deletes (never a tombstone, which would block a later backup of that photo).
- **InBody in a check-in works without Pro** (my call, §10: coaching needs it): the check-in's scan
  and its body fat row skip the Pro gate; elsewhere unchanged.
- **The pose outline shows before the system camera** (my call): `image_picker`'s camera takes no
  overlay; a sheet draws the pose and says how to stand, then the camera opens.
- **Submitting needs a connection** (my call): photos upload then; offline, the draft is kept with
  "You're offline. Your check-in is kept; send it when you're connected." Drafts are prefs JSON per
  uid (as `builder_draft_store.dart`).
- **"Coach › Templates › Import"** is covered by the editor's existing **Save as template** after
  an import (there is no Templates screen); the import entry is in **Send a program**.
- **The coach reads check-ins by link** (`whereEquals('linkId')`, limit 50) and follows them through
  the requests stream (a request turns `answered` when its check-in lands), since a coach
  `newestChange` listener on `checkins` can't be filtered by link.

## Global Constraints

- Everything in plans 1–3's Global Constraints still holds (`tr()` with Arabic in the same task in
  `lib/l10n/ar_catalog.dart` / `tool/l10n/ar/extra.json`; `PositionedDirectional` /
  `EdgeInsetsDirectional`; no whole-file `dart format`; region `europe-west1`; offline calls fail
  within 15 s with a line (the import within 65 s); In-app paths say "Settings › Account › Coach"
  and "Clients", Ruling 8).
- Nothing coach-related runs or shows unless `CoachGate.enabled` (Ruling 7), and routes wait on
  `CoachGate.settled` (Q3, Q12–Q15); taps are held as plan 3's `PushLinks` holds them.
- Coaches never write under `users/{client}`; functions write as `deviceId: 'coach'`, `stamped()`,
  head `lastWriteAt` moved (`put`, `touchHead` in `functions/src/mcp/routines.ts`).
- Push data is exactly `{type, linkId, targetId}`; copy in `push.ts` per language with U+2068/U+2069
  isolates in Arabic; never a weight, InBody value, note or photo in a payload or notification.
- Every trigger push is claimed (`coach_pushes`, `expireAt` 30 days) before sending; no wall clock
  in tests (functions: `deps.now()`; Dart: `package:clock` with `withClock`/`fakeAsync`).
- Rules: every new `allow` starts with `isOwner(` or keeps the coach branch inside the existing
  `coachOf(userId) && …` form (`test/cloud/firebase_config_test.dart`); a coach reads a photo
  record or image only when its `sharedWithLink` is his active link; never `checkins` of another link.
- Limits (exact): 14 MB and 20 pages a PDF; 100 imports a coach a month; 50 s model deadline;
  1600 px JPEG quality 85 for a shared photo; at most 20 photos a share; 5 requests a link a day;
  note at most 1000 characters; reminder 2 days after a request; scheduler every 15 minutes.
- New packages: `pdf-lib` (functions) and `image` (direct, at the locked 4.10.1); each gets a
  `docs/plan/decisions.md` entry (`## ` heading with plan, date, source; bold decision, then why),
  and so does the Gemini choice. Nothing else.
- Run `flutter analyze` and the task's tests after each task; `flutter test`,
  `npm --prefix functions test` and `npm --prefix tool/firestore_rules_test run test:emulator` at the end.
- No deploys. Owner steps go to `docs/plan/manual-steps.md` (Task 13).

## Review Focus

1. **A photo shared with a coach after the link ends and is made again**: nothing shared before the
   end is readable after the re-link, on either phone or in Storage. Tests in Task 2, Task 3 and Task 6.
2. **Photo backup turned off or on while photos are shared**: shared images and records survive the
   purge; unsharing with backup on keeps the backed-up image; a backed-up photo is never uploaded
   twice. Tests in Task 5 and Task 6.
3. **A repeat across a DST change, in a zone other than the coach's, or a scheduler that was down**:
   the request lands at the client's local weekday and time; a run more than 12 h late skips to the
   next week, never sends two. Tests in Task 1 and Task 2.
4. **A check-in answered offline, interrupted, or sent twice**: the draft survives closing the app;
   offline Submit keeps it with the offline line and writes nothing; a second Submit for an answered
   request is refused on the phone, and the coach hears one push. Tests in Task 2 and Task 9.
5. **A PDF that isn't what it should be** (scanned, Arabic, a menu not a plan, 15 MB, 30 pages,
   encrypted, the model answering nonsense or too slowly): one clear line, nothing half-imported,
   the allowance untouched. Tests in Task 11 and Task 12.

---

### Task 1: Check-in requests and repeats (functions)

**Files:**
- Create: `functions/src/coach/checkins.ts`, `functions/test/coach_checkins.test.ts`
- Modify: `functions/src/mcp/store.ts` (`Query.where` op `'==' | '<='`; `MemoryStore`),
  `functions/src/mcp/firestore_store.ts`, `functions/src/coach/server.ts` (route),
  `functions/src/coach/links.ts` (`acceptInvite` and `endLink` clear the four link fields)

**Interfaces:**
- Consumes: `CoachError`, `requireCoach`, `parseBody`, `Account.requireBackup` (as `sendProgram`).
- Produces:
  - `export type CheckinPart = 'inbody' | 'photos' | 'weight' | 'note';` `export const checkinParts: CheckinPart[]` in that order.
  - `export interface CheckinRepeat { parts: CheckinPart[]; weekday: number; minute: number; tz: string }`
  - `export function nextDue(after: number, weekday: number, minute: number, tz: string): number` —
    the first instant strictly after `after` whose local weekday (1 = Monday) and minute of day in
    `tz` match, through `Intl.DateTimeFormat` (no library); a local time skipped by DST lands on the
    first valid minute after it.
  - `export const maxCheckinsPerDay = 5; export const reminderAfterMs = 2 * 86_400_000;`
  - `export async function createRequest(store: Store, linkId: string, link: Data, parts: CheckinPart[], dueAt: number, repeat: boolean, id: string): Promise<boolean>`
    — one transaction: writes `users/{client}/checkinRequests/{id}` `{linkId, coachName, parts,
    createdAt: serverTime, dueAt, repeat, status:'open'}` (false if `id` exists), marks the link's
    other `open` requests `replaced`, sets the link's `checkinOpen: id`, `checkinRemindAt: dueAt + reminderAfterMs`.
  - `export async function requestCheckin(store: Store, coachUid: string, clientUid: string, body: Record<string, unknown>, now: number): Promise<{ id: string | null; repeat: (CheckinRepeat & { nextAt: number }) | null }>`
    — body `{parts: CheckinPart[] (1–4, no repeats), now?: boolean, repeat?: {weekday, minute, tz} | null}`;
    `now` → `createRequest` with a random id and `dueAt = now`; `repeat` object → stores
    `checkinRepeat` (tz = `profiles/{client}.tz` when set, else the body's) and
    `checkinNextAt = nextDue(now, …)`; `repeat: null` → clears both. Errors: 403 `notLinked`,
    409 `backupOff`, 400 `badRequest` (no `now` and no `repeat` key, bad part, bad weekday/minute,
    tz not a valid IANA zone), 429 `tooManyCheckins` (5 created for the link this UTC day).
  - Route `POST /api/coach/clients/{clientUid}/checkins` → 201 `{id, repeat}`; coach-only.
  - `Query.where` accepts `['field', '<=', number]`; `FirestoreStore` maps it to `where(field, '<=', v)`.

- [ ] **Step 1: Failing tests** in `functions/test/coach_checkins.test.ts` (MemoryStore, link `c1_u1` active, `profiles/u1 {name:'Mona', tz:'Africa/Cairo'}`):
  - `nextDue: Friday 18:00 in Cairo from Wednesday` —
    `assert.equal(new Date(nextDue(Date.UTC(2026, 10, 4, 10), 5, 18 * 60, 'Africa/Cairo')).toISOString(), '2026-11-06T16:00:00.000Z')`.
  - `nextDue: the same minute is not "after"`; `nextDue across Cairo's DST start (last Friday of April 2027, 00:00 skipped) lands at 01:00`;
    `nextDue in America/New_York across 7 Mar 2027`.
  - `ask now writes an open request and the link's open and remind fields`
    (`link.checkinRemindAt === now + 2 * 86_400_000`); `a second ask now marks the first replaced`.
  - `repeat Friday 18:00 stores checkinRepeat with the client's tz and checkinNextAt`; `the body's tz is used when the profile has none`;
    `repeat null clears both`; `{parts:['inbody']}` alone → 400; `parts ['x'] → 400`; `tz 'Mars/Base' → 400`.
  - `the sixth ask in a day → 429 tooManyCheckins`; `ended link → 403 notLinked`; `client backup off → 409 backupOff`;
    `the client calling it → 403 notAllowed` (no `coach_access`).
  - `accept and end clear checkinRepeat, checkinNextAt, checkinOpen and checkinRemindAt` (in `coach.test.ts`).
  - `MemoryStore '<=' filters numbers and skips missing fields`.
- [ ] **Step 2: Run** `npm --prefix functions test` — FAIL.
- [ ] **Step 3: Implement**.
- [ ] **Step 4: Run** `npm --prefix functions test` and `npm --prefix functions run build` — PASS.
- [ ] **Step 5: Commit** `Coach asks for check-ins, now or on a weekly repeat (coach-4 T1)`.

### Task 2: Check-in and photo pushes, the scheduler, unsharing on end (functions)

**Files:**
- Create: `functions/src/coach/photos.ts`, `functions/test/coach_checkin_triggers.test.ts`
- Modify: `functions/src/coach/push.ts` (kinds, copy, `CopyArgs`), `functions/src/coach/triggers.ts`
  (export `claim`; new handlers; `onCoachEvent`), `functions/src/index.ts`, `functions/test/coach_push.test.ts`

**Interfaces:**
- Consumes: Task 1's `createRequest`, `nextDue`, `CheckinPart`; plan 3's `notify`, `claim`, `eventWindowMs`, `nameOf`; `put`, `touchHead`, `coachDevice`.
- Produces:
  - `PushKind` gains `'checkinRequested' | 'checkinReminder' | 'checkinSubmitted' | 'photosShared'`;
    `CopyArgs` gains `parts?: CheckinPart[]`, `count?: number`. Parts read en `InBody`, `photos`,
    `weight`, `a note`, joined "A and B" / "A, B and C"; ar `InBody`, `الصور`, `الوزن`, `ملاحظة`,
    joined "A و B" / "A، B و C". Copy (exact):

| Kind | en title | en body | ar title | ar body |
|---|---|---|---|---|
| checkinRequested | {coach} wants your check-in: {parts} | Open it to send it. | يطلب {coach} متابعتك: {parts} | افتحها لترسلها. |
| checkinReminder | {coach} is waiting for your check-in | It takes a minute: {parts}. | ينتظر {coach} متابعتك | تستغرق دقيقة: {parts}. |
| checkinSubmitted | {client} sent their check-in | Tap to see it beside the last one. | أرسل {client} متابعته | اضغط لتراها بجانب السابقة. |
| photosShared | {client} shared {count} photos ("a photo" when 1) | Tap to see them. | شارك {client} صورًا ({count}) | اضغط لتراها. |

  - `export async function onCheckinRequestCreated(deps: PushDeps, clientUid: string, id: string, doc: Data): Promise<void>`
    — `status == 'open'`, link `doc.linkId` active and its client, `now - dueAt <= eventWindowMs`;
    claim `checkin|req|{client}|{id}`; `checkinRequested` to the client, `coach` = `doc.coachName`,
    data `{linkId, targetId: id}`, group `checkin`.
  - `export async function onCheckinCreated(deps: PushDeps, clientUid: string, id: string, doc: Data): Promise<void>`
    — the synced doc: not `deleted`, `linkId` is the client's active link; if `requestId` names an
    `open` request of that link: set it `{status:'answered', answeredAt: serverTime, checkinId: id}`
    and clear the link's `checkinOpen`/`checkinRemindAt` when they name it; then, when
    `now - submittedAt <= eventWindowMs`, claim `checkin|done|{client}|{id}` and push
    `checkinSubmitted` to the coach (`client` = profile name), data `{linkId, targetId: id}`, group `checkin`.
  - `export const maxPhotoPushesPerDay = 10;`
    `export async function onCoachEvent(deps: PushDeps, clientUid: string, id: string, doc: Data): Promise<void>`
    — `workoutFinished` → plan 3's `onWorkoutEvent`; `photosShared` → counts `doc.photoIds` (1–20
    strings) whose `users/{client}/photos/{pid}` is live with `sharedWithLink ==` the active link;
    0 → nothing; claim `photos|{client}|{id}` with the day cap (as workouts); `photosShared` to the
    coach with `count`, data `{linkId, targetId: ''}`, group `photos`.
  - `export async function runCheckinSchedule(deps: PushDeps, now: number): Promise<{ created: number; reminded: number; skipped: number }>`
    — `coachLinks where checkinNextAt <= now`: not active → clear the repeat fields; due more than
    `eventWindowMs` ago → `skipped`, else `createRequest` with id `r_` + `pushTag('repeat', linkId)` + `_` + `checkinNextAt`
    (idempotent) and `repeat: true`; both cases set `checkinNextAt = nextDue(now, …)`. Then
    `coachLinks where checkinRemindAt <= now`: active, `checkinOpen` request still `open` → claim
    `checkin|remind|{client}|{requestId}`, push `checkinReminder` (parts from the request), and clear
    `checkinRemindAt`.
  - `photos.ts`: `export interface MediaDeps { store: Store; deleteFile(path: string): Promise<void>; now(): number }`;
    `export async function unshareLink(deps: MediaDeps, linkId: string, clientUid: string): Promise<number>`
    — every `users/{client}/photos` record with `sharedWithLink == linkId`: the client's head
    `consent.photosAt` is an int → `put` the record without `sharedWithLink` (stamped,
    `coachDevice`) and `touchHead`; else `deleteFile('users/{client}/photos/{id}')` then delete the
    record. Returns the count. Also clears the link's four check-in fields.
  - `index.ts`: `coachCheckinRequestPush` (`users/{uid}/checkinRequests/{id}` `onCreate`),
    `coachCheckinPush` (`users/{uid}/checkins/{id}` `onCreate`), `coachWorkoutPush` now calls
    `onCoachEvent`; `coachLinkPush` also runs `unshareLink` when `before.status == 'active'` and
    `after.status == 'ended'`; `coachCheckinSchedule = onSchedule({ schedule: 'every 15 minutes', region: 'europe-west1', timeZone: 'UTC' }, …)`
    (`firebase-functions/v2/scheduler`); `MediaDeps.deleteFile` ignores a 404.

- [ ] **Step 1: Failing tests** (MemoryStore, `FakeMessenger`, tokens on both sides):
  - copy: `checkinRequested en with InBody and photos` →
    `'Coach Karim wants your check-in: InBody and photos'`; `three parts read "InBody, photos and weight"`;
    `Arabic isolates the coach name`; `photosShared count 1 reads "Mona shared a photo"`; the every-kind loop covers 11 kinds.
  - `a request pushes the client once` (run twice → one send); `a request on an ended link pushes nothing`;
    `a repeat created 13 h after its due time pushes nothing`.
  - `a check-in answers its request, clears the link's reminder and pushes the coach "Mona sent their check-in"`
    (`targetId` = the check-in id); `a check-in for another link's request leaves it open`;
    `submitted 13 h ago: answered, no push`; `a tombstone does nothing`.
  - `photos event: two of three ids shared with the link → "Mona shared 2 photos"`; `none shared → nothing`;
    `the eleventh event of the day → nothing`.
  - schedule: `a due repeat creates one request and moves checkinNextAt a week on`;
    `run twice at the same now → one request`; `due 13 h ago → skipped, next week set, no request`;
    `an ended link's repeat is cleared`; `an open request 2 days old reminds once`; `an answered one doesn't`.
  - `unshareLink with backup on clears sharedWithLink with deviceId coach and moves the head`;
    `with backup off deletes the file and the record`; `photos shared with another link are untouched`.
- [ ] **Step 2: Run** `npm --prefix functions test` — FAIL.
- [ ] **Step 3: Implement**.
- [ ] **Step 4: Run** `npm --prefix functions test` and `npm --prefix functions run build` — PASS.
- [ ] **Step 5: Commit** `Check-in and shared-photo pushes, the repeat scheduler, unsharing when a link ends (coach-4 T2)`.

### Task 3: Rules for check-ins, requests and shared photos

**Files:**
- Modify: `firestore.rules`, `storage.rules`, `firestore.indexes.json`,
  `tool/firestore_rules_test/rules.test.mjs`, `tool/firestore_rules_test/storage.test.mjs`,
  `lib/services/cloud/cloud_data_eraser.dart` (`collections` gains `'checkins'`, `coachCollections`
  gains `'checkinRequests'`), `lib/services/cloud/fake_sync_remote.dart` (`checkins` synced; the
  photo and check-in coach reads as below), `test/cloud/cloud_data_eraser_test.dart`

**Interfaces:**
- Produces:
  - `syncedCollection` gains `'checkins'`. The generic read's coach branch gains
    `|| collection == 'checkins' && resource.data.get('linkId', '') == request.auth.uid + '_' + userId`
    and `|| collection == 'photos' && resource.data.get('sharedWithLink', '') == request.auth.uid + '_' + userId`.
  - Photo record create/update additionally: `sharedWithLink` absent, null, or a string `s` with
    `s == s.split('_')[0] + '_' + userId && activeLink(s.split('_')[0], userId)`; `pose` absent or in
    `['front', 'side', 'back']`; `checkinId` absent or a string ≤ 128.
  - `match /users/{userId}/checkinRequests/{id}`: `allow read: if isOwner(userId) || coachOf(userId) && resource.data.linkId == request.auth.uid + '_' + userId;`
    (writes: Admin only; the generic owner delete stays for erase).
  - `validCoachEvent` also takes `kind == 'photosShared'` with keys exactly `['kind', 'photoIds', 'at']`,
    `photoIds` a list of 1–20, `at == request.time`.
  - `validProfile` keys gain `'tz'`: `optMatch(data, 'tz', '^[A-Za-z0-9_+\\-/]{1,64}$')`.
  - Storage `users/{userId}/photos/{photoId}` read also when `request.auth != null && activeLink(request.auth.uid, userId)
    && firestore.get(/databases/(default)/documents/users/$(userId)/photos/$(photoId)).data.get('sharedWithLink', '') == request.auth.uid + '_' + userId`.
  - `firestore.indexes.json`: `checkinRequests` (`linkId` asc, `createdAt` desc).

- [ ] **Step 1: Failing rules tests**:
  - `checkins: the owner writes a stamped one; the linked coach reads one with his linkId`;
    `the coach can't read one with another linkId, nor list without the filter, nor after the link ends`;
    `the coach can't write one`.
  - `checkinRequests: the owner reads; the coach reads his link's; the owner can't create; the coach can't update`.
  - `photos: a record shared with the active link is read by its coach`; `never shared → refused`;
    `shared with an ended link → refused`; `the client can't share with a coach she isn't linked to`
    (`sharedWithLink: 'stranger_client1'` refused); `pose 'top' refused`.
  - storage: `the coach reads a shared photo's image`; `not shared → refused`; `link ended → refused`;
    `a stranger → refused`; `the coach can't write it`.
  - `coachEvents: photosShared with 3 ids is created; 21 ids or an extra key refused`.
  - `profiles: tz 'Africa/Cairo' accepted, 'Cairo time!' refused`.
  - Dart: `eraseUserData deletes checkins and checkinRequests`; `the eraser's collections match syncedCollection()`
    (the existing test, now with `checkins`).
- [ ] **Step 2: Run** `npm --prefix tool/firestore_rules_test run test:emulator` and
  `flutter test test/cloud/cloud_data_eraser_test.dart test/cloud/firebase_config_test.dart` — FAIL.
- [ ] **Step 3: Implement**.
- [ ] **Step 4: Run** both — PASS.
- [ ] **Step 5: Commit** `Rules: check-ins by link, requests, photos shared one at a time (coach-4 T3)`.

### Task 4: The check-ins table and model (schema v9)

**Files:**
- Create: `lib/models/checkin.dart`, `lib/db/repositories/checkin_repository.dart`, `lib/state/checkin_store.dart`
- Modify: `lib/db/schema.dart` (`version = 9`), `lib/db/database_helper.dart` (migration `9`),
  `lib/services/cloud/sync_schema.dart` (`SyncEntity.checkin`, `_checkin` after `_measurement`),
  `lib/services/cloud/client_data.dart` (`ClientCollection.checkins`; `FakeClientData` allows it
  only through `whereEquals('linkId', '{coach}_{client}')`), `lib/main.dart`, `test/support/harness.dart`,
  `test/db/schema_snapshot.dart`
- Test: `test/db/migration_test.dart`, `test/models/checkin_test.dart`, `test/state/checkin_store_test.dart`,
  `test/cloud/sync_schema_test.dart`

**Interfaces:**
- Produces:
  - `enum CheckinPart { inbody, photos, weight, note }` (names = the server's strings);
    `enum PhotoPose { front, side, back }`.
  - `class Checkin { final String id, linkId; final String? requestId; final DateTime submittedAt; final double? weightKg; final Map<MeasurementKind, double> inbody; final String? note; final List<String> photoIds, measurementIds; }`
    with `toRow()` / `fromRow()`.
  - Table `checkins`: `id TEXT PRIMARY KEY, updated_at INTEGER, link_id TEXT NOT NULL, request_id TEXT,
    submitted_at INTEGER NOT NULL, weight_kg REAL, inbody TEXT, note TEXT, photo_ids TEXT NOT NULL DEFAULT '[]',
    measurement_ids TEXT NOT NULL DEFAULT '[]'` plus the sync triggers `SyncTriggers.create(9)` makes.
  - `_checkin`: collection `checkins`, fields (since 9) `linkId` (text, required), `requestId`,
    `submittedAt` (integer, required), `weightKg` (real), `inbody` (json), `note`, `photoIds` (json),
    `measurementIds` (json); `rule: 'Created once by the client; last writer wins.'`; not `bodyData`.
  - `class CheckinRepository { Future<void> insert(Checkin c); Future<List<Checkin>> all(); }`;
    `class CheckinStore extends ChangeNotifier { List<Checkin> get all; Checkin? forRequest(String requestId); Future<void> add(Checkin c); Future<void> load(); }`
    (reloads after a sync pull like `BodyStore`).
- [ ] **Step 1: Failing tests**: `a v8 database migrates to v9 with an empty checkins table and its triggers`
  (the migration test's pattern); `fresh v9 matches the snapshot`; `a check-in round-trips through
  rowToFields/fieldsToRow` (`inbody {bodyFat: 18.5}` survives); `inserting queues one outbox row`;
  `forRequest finds the answer`; `FakeClientData refuses checkins by changedSince, allows whereEquals(linkId)`.
- [ ] **Step 2: Run** the four test files — FAIL.
- [ ] **Step 3: Implement**.
- [ ] **Step 4: Run** them plus `flutter test test/db test/cloud` — PASS.
- [ ] **Step 5: Commit** `Check-ins: a synced table, schema v9 (coach-4 T4)`.

### Task 5: Photo records that remember sharing, and the 1600 px JPEG

**Files:**
- Create: `lib/services/image_shrinker.dart`, `test/services/image_shrinker_test.dart`
- Modify: `pubspec.yaml` (`image: 4.10.1` direct), `docs/plan/decisions.md`, `lib/models/progress_photo.dart`,
  `lib/state/progress_photo_store.dart`, `lib/services/cloud/photo_backup.dart` (`fieldsOf`,
  `fingerprint`, `photoFrom`, `_purge`), `lib/main.dart`
- Test: `test/models/progress_photo_test.dart`, `test/state/progress_photo_store_test.dart`, `test/cloud/photo_backup_test.dart`

**Interfaces:**
- Produces:
  - `ProgressPhoto` gains `final String? sharedWith` (a link id), `final String? checkinId`,
    `final PhotoPose? pose`; stored in the Hive map as `sharedWith`, `checkinId`, `pose` only when set.
  - `ProgressPhotoStore.add(List<String> sourcePaths, {required DateTime takenAt, String? checkinId, PhotoPose? pose})`;
    `Future<void> setShared(List<String> ids, String? linkId)`; `List<ProgressPhoto> get shared`.
  - `PhotoBackup.fieldsOf` adds `sharedWithLink`, `checkinId`, `pose` (null when unset);
    `fingerprint` includes them; `photoFrom` reads them; `_purge` skips (keeps) records whose
    `sharedWithLink` is set and keeps their images (deleted one by one, not `deleteAll`).
  - `abstract interface class ImageShrinker { Future<File> jpegAtMost(File source, Directory into, {int longest = 1600}); }`;
    `class IsolateImageShrinker implements ImageShrinker` — `Isolate.run`: a JPEG whose longest side is
    ≤ `longest` comes back as is; else `decodeImage`, `copyResize` to `longest` on the long side,
    `encodeJpg(quality: 85)` into `into`. `FakeImageShrinker` returns the source and logs it.
- [ ] **Step 1: Failing tests**: shrinker `a 3000×2000 PNG becomes a 1600×1067 JPEG` (`decodeJpg` of the
  output); `a 1440 px JPEG is returned untouched` (same path); `an undecodable file throws`;
  model `sharedWith, checkinId and pose round-trip; a photo without them is stored as before`;
  backup `a shared photo's record carries sharedWithLink`; `a pulled record with sharedWithLink marks the photo shared`;
  `turning backup off keeps shared photos' images and records and deletes the rest`.
- [ ] **Step 2: Run** the four test files — FAIL.
- [ ] **Step 3: Implement**; the `decisions.md` entry (why `image`: pure Dart, already in the lock
  through a dependency, no native plugin for one resize; run in an isolate).
- [ ] **Step 4: Run** them plus `flutter test test/cloud/photo_backup_test.dart test/screens/progress_photos_screen_test.dart` — PASS.
- [ ] **Step 5: Commit** `Progress photos remember sharing; backup off keeps shared ones; 1600 px JPEG (coach-4 T5)`.

### Task 6: Sharing photos with the coach from the gallery

**Files:**
- Create: `lib/services/cloud/photo_sharing.dart`, `lib/state/photo_share_links.dart`
- Modify: `lib/services/cloud/coach_events.dart` (`photosShared`), `lib/screens/progress_photos_screen.dart`,
  `lib/main.dart`, `test/support/harness.dart`, Arabic catalog
- Test: `test/services/cloud/photo_sharing_test.dart`, `test/screens/progress_photos_share_test.dart`

**Interfaces:**
- Consumes: Task 5; `SyncRemote.commit/fetch/hardDelete`, `PhotoStorage`, `PhotoBackupController.on/inCloud`,
  `CoachEvents` (plan 3), `MyCoach`, `CoachGate`, `AccountController`.
- Produces:
  - `CoachEvents.photosShared(String uid, String eventId, List<String> photoIds) → Future<void>`
    (`{kind:'photosShared', photoIds, at: serverTimestamp()}`, 15 s timeout); `FakeCoachEvents`
    records `List<({String uid, String eventId, List<String> photoIds})> photoEvents`.
  - `class PhotoSharing { PhotoSharing({required ProgressPhotoStore store, required SyncRemote remote, required PhotoStorage files, required PhotoBackupController backup, required ImageShrinker shrinker, required CoachEvents events, required String installId, required Directory temp}); Future<int> share(String uid, String linkId, List<String> ids, {bool announce = true}); Future<void> unshare(String uid, List<String> ids); Future<void> forgetOtherLinks(String? activeLinkId); }`
    — `share` (at most 20): a photo not in the cloud is shrunk and uploaded (`image/jpeg`), then its
    record committed with `sharedWithLink` stamped by this install (as `PhotoBackup` writes it);
    `setShared` locally after the write; `announce` → one `photosShared` event (uuid id) for the
    batch. `unshare`: backup on and in the cloud → the record without `sharedWithLink`; else delete
    the image, then `hardDelete` the record. `forgetOtherLinks` clears local marks of any other link
    (the server already unshared them, Task 2). Failures throw `PhotoStorageException` / `SyncRemoteException`.
  - `class PhotoShareLinks` — follows `MyCoach`; on a change calls `forgetOtherLinks(link?.id)`.
  - Gallery: each shared photo shows a small mark "Shared with Coach {0}"; a **Select** mode with
    **Share with coach** (only with an active link) and **Stop sharing**; a **Shared** filter chip;
    the photo's own page has **Stop sharing**. Copy: "Shared {0} with Coach {1}.", "Stopped sharing
    {0}.", "Your coach sees only the photos you share.", offline "You're offline. Connect and try again."
- [ ] **Step 1: Failing tests**: service (fakes) `backup off: sharing uploads a shrunk JPEG and a record with sharedWithLink`;
  `backup on and backed up: only the record changes, no upload` (`files.uploads` empty);
  `one event for a batch of three`; `announce false writes no event`; `unshare with backup off deletes image and record`;
  `unshare with backup on keeps the image`; `a failed upload marks nothing shared`; `21 ids → ArgumentError`;
  `a link change clears the old link's marks`. Screen: `select two, Share with coach → marks and the snack`;
  `the Shared filter shows only shared`; `no coach: no Share with coach`; `gate off: no mark, no Select share`;
  `Arabic at text scale 2.0 on 320×568: the selection bar's buttons are reachable`.
- [ ] **Step 2: Run** the two test files — FAIL.
- [ ] **Step 3: Implement**.
- [ ] **Step 4: Run** them, `flutter test test/screens/progress_photos_screen_test.dart test/l10n` — PASS.
- [ ] **Step 5: Commit** `Share progress photos with the coach, one at a time (coach-4 T6)`.

### Task 7: Requests in the app: API, streams, time zone

**Files:**
- Create: `lib/services/cloud/checkin_requests.dart` (interface, Firestore, fake)
- Modify: `lib/models/checkin.dart` (`PendingCheckin`, `CheckinRepeatInfo`), `lib/models/coach_link.dart`
  (`checkinRepeat`), `lib/models/public_profile.dart` (`tz`), `lib/services/cloud/public_profiles.dart`
  (`saveTz`), `lib/state/account_name.dart`, `lib/services/cloud/coach_api.dart`,
  `lib/services/cloud/coach_links.dart` (`FakeCoachApi.requestCheckin`), `lib/state/coach_controller.dart`,
  `lib/state/coach_streams.dart` (`openCheckinsStream`), `lib/main.dart`, `test/support/harness.dart`
- Test: `test/cloud/coach_api_test.dart`, `test/cloud/checkin_requests_test.dart`, `test/state/coach_streams_test.dart`,
  `test/state/account_name_test.dart`, `test/state/coach_controller_test.dart`

**Interfaces:**
- Consumes: Task 1's route and codes.
- Produces:
  - `class PendingCheckin { final String id, linkId, coachName; final Set<CheckinPart> parts; final DateTime createdAt, dueAt; final bool repeat; final String status; final String? checkinId; }` (`fromJson`, Timestamps converted first, P20).
  - `class CheckinRepeatInfo { final Set<CheckinPart> parts; final int weekday, minute; final String tz; final DateTime nextAt; }`; `CoachLink.checkinRepeat` (`CheckinRepeatInfo?`).
  - `abstract interface class CheckinRequests { Stream<List<PendingCheckin>> openFor(String clientUid); Stream<List<PendingCheckin>> ofLink(String clientUid, String linkId, {int limit = 30}); }`
    — Firestore: `status == 'open'`; `linkId ==` ordered `createdAt` desc. `FakeCheckinRequests`
    (`put`, `answer(id, checkinId)`) enforces the Task 3 reads.
  - `Stream<List<PendingCheckin>> openCheckinsStream({required AccountController account, required CoachGate gate, required CheckinRequests requests, required CoachLinks links})`
    — `pendingProgramsStream`'s shape: only the active link's requests created since it began, newest first; provided as `StreamProvider<List<PendingCheckin>>`.
  - `CoachApi.requestCheckin(String clientUid, {required Set<CheckinPart> parts, bool now = false, ({int weekday, int minute, String tz})? repeat, bool stopRepeat = false}) → Future<({String? id, CheckinRepeatInfo? repeat})>`;
    `CoachApiError.tooManyCheckins` "You've asked for 5 check-ins today. Try again tomorrow."
  - `CoachController.requestCheckin(...)` (same parameters) `→ Future<({String? id, CheckinRepeatInfo? repeat})?>` (null on error, `error` set).
  - `PublicProfile.tz` (`String?`); `PublicProfiles.saveTz(String uid, String tz)`; `AccountName` mirrors
    `FlutterTimezone.getLocalTimezone()` once per sign-in and on resume when it changed (skipped without a profile name, P11).
- [ ] **Step 1: Failing tests**: API `requestCheckin posts {parts:['photos','weight'], now:true}`;
  `repeat posts {repeat:{weekday:5, minute:1080, tz:'Africa/Cairo'}}`; `stopRepeat posts {repeat:null}`;
  `429 tooManyCheckins maps`; requests fake `the coach sees only his link's`; stream `a request of an ended link isn't shown`,
  `an answered one leaves the list`; `AccountName writes tz once signed in` (`expect(profiles['u1']!.tz, 'Africa/Cairo')`);
  `CoachLink parses checkinRepeat`.
- [ ] **Step 2: Run** the five test files — FAIL.
- [ ] **Step 3: Implement**.
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `Check-in requests in the app: API, live streams, the client's time zone (coach-4 T7)`.

### Task 8: The coach asks: the Check-ins tab

**Files:**
- Create: `lib/screens/coach/client_checkins_tab.dart`, `lib/screens/coach/ask_checkin_sheet.dart`,
  `lib/services/cloud/shared_photos.dart` (interface, Firestore + Storage, fake)
- Modify: `lib/screens/coach/client_screen.dart` (a fifth tab **Check-ins**, between Body and Plan;
  `ClientScreen({required ClientSummary client, String? tab})`), `lib/app_routes.dart` (`coachClient`
  passes `'tab'`), `lib/main.dart`, `test/support/harness.dart`, Arabic catalog
- Test: `test/screens/coach/client_checkins_test.dart`, `test/services/cloud/shared_photos_test.dart`

**Interfaces:**
- Consumes: Task 7's `CheckinRequests.ofLink`, `CoachController.requestCheckin`, `CoachLink.checkinRepeat`;
  `ClientDataSource.whereEquals`; Task 4's `Checkin`.
- Produces:
  - `class SharedPhoto { final String id; final DateTime takenAt; final PhotoPose? pose; final String? checkinId; }`;
    `abstract interface class SharedPhotos { Future<List<SharedPhoto>> of(String clientUid, String linkId); Future<Uint8List> image(String clientUid, String photoId); }`
    — Firestore: `photos where sharedWithLink == linkId` (limit 200, live docs only); Storage `getData`
    (10 MB cap), kept in a memory cache of the last 50 images (P12: nothing stored).
  - Tab: **Ask for a check-in** → `showAskCheckinSheet(context, ClientSummary)`: four switches
    (InBody, Photos: front, side and back, Weight, Note; Photos and Weight on by default), then
    **Ask now** or **Repeat** with a weekday and a time "in {0}'s time ({1})" (the profile's tz, else
    this phone's); a running repeat shows "Every {weekday} at {time}" with **Stop**. Below: the
    requests, newest first ("Asked {date}: {parts}" with "Waiting" / "Answered {date}" / "Replaced"),
    an answered one opening the review (Task 10), then **Shared photos** (a grid of `SharedPhotos.of`).
    Liveness: the requests stream; each change re-reads the check-ins by link.
- [ ] **Step 1: Failing tests** (`FakeCoachApi`, `FakeCheckinRequests`, `FakeClientData`, `FakeSharedPhotos`):
  `Ask now with photos and weight calls requestCheckin(parts: {photos, weight}, now: true)`;
  `the sheet's repeat sends weekday 5 minute 1080 in Mona's zone`; `a repeat shows "Every Friday at 6:00 PM" and Stop clears it`;
  `a waiting request shows Waiting, an answered one opens its check-in`; `shared photos show; none: "Mona hasn't shared any photos."`;
  `offline Ask keeps the sheet with the offline line`; `tab: 'checkins' opens on the tab`;
  `Arabic at text scale 2.0 on 320×568: Ask now reachable`. Shared photos fake: `the cache serves a second read without a fetch`.
- [ ] **Step 2: Run** the two test files — FAIL.
- [ ] **Step 3: Implement**.
- [ ] **Step 4: Run** — PASS, plus `flutter test test/screens/coach test/l10n`.
- [ ] **Step 5: Commit** `Client page: ask for a check-in, repeats, shared photos (coach-4 T8)`.

### Task 9: The client answers: the Check-in screen

**Files:**
- Create: `lib/screens/checkin_screen.dart`, `lib/state/checkin_draft_store.dart`, `lib/widgets/pose_outline.dart`,
  `lib/widgets/coach_checkin_card.dart`
- Modify: `lib/app_routes.dart` (`checkin = '/checkin'` `{'requestId'}`, guarded `{signedIn, backupOn, coach}`),
  `lib/state/client_coach_controller.dart` (`submitCheckin`), `lib/screens/inbody_scan_screen.dart`
  (`scanInBodySheet(context, {bool forCheckin = false})`, `typeInBodyScan` likewise; the screen's
  body-fat Pro rule off when `forCheckin`), `lib/screens/home_screen.dart` (the card under the coach
  program card), `lib/screens/coach/my_coach_screen.dart` (open requests row), `lib/main.dart`, Arabic catalog
- Test: `test/screens/checkin_screen_test.dart`, `test/state/checkin_draft_store_test.dart`,
  `test/state/client_coach_controller_test.dart`, `test/widgets/coach_checkin_card_test.dart`

**Interfaces:**
- Consumes: `openCheckinsStream` (Task 7), `PhotoSharing.share` (Task 6), `CheckinStore.add/forRequest` (Task 4),
  `BodyStore.add` / `saveScan`, `ProgressPhotoStore.add(checkinId:, pose:)`, `PhotoService.takeProgressPhoto/chooseProgressPhoto`,
  `ClientCoachController._ensureBodyConsent`, `SyncController`.
- Produces:
  - `class CheckinDraft { final String requestId; final Map<PhotoPose, String> photoIds; final String? scanId; final double? weightKg; final String? note; }`;
    `class CheckinDraftStore { CheckinDraftStore(SharedPreferences prefs); CheckinDraft? of(String uid); Future<void> save(String uid, CheckinDraft d); Future<void> clear(String uid); }`
    (key `coach.checkin.draft.<uid>`; a draft for another request is replaced).
  - `ClientCoachController.submitCheckin(PendingCheckin request, CheckinDraft draft) → Future<bool>` —
    refuses (`checkinAnswered` "You've already sent this check-in.") when `CheckinStore.forRequest`
    has one; offline → `offline` and writes nothing; body parts → `_ensureBodyConsent()` first; then
    the weight measurement, `PhotoSharing.share(uid, linkId, photoIds, announce: false)`, then
    `CheckinStore.add(Checkin(linkId, requestId, submittedAt: clock.now(), weightKg, inbody from the scan, note, photoIds, measurementIds))`,
    `sync.runNow()`, draft cleared.
  - `CheckinScreen({required String requestId})`: title "Check-in for Coach {0}"; only the asked parts,
    in order InBody, photos, weight, note: InBody **Scan a sheet** / **Type it in** (`forCheckin: true`);
    photos Front, Side, Back each **Take** (the pose sheet with `PoseOutline`, then the camera) or
    **From your photos** (the gallery picker); weight in the lifter's unit; note (1000 characters).
    The draft saves after every change. **Send to Coach {0}** is on once every asked part has a value.
    Lines: "Your coach sees what you send here, and these photos in your gallery as shared.",
    body consent "Sending your weight or InBody stores it in your cloud backup so your coach can see it.",
    after send "Sent. Coach {0} will see it shortly." A request no longer open → "This check-in isn't
    open any more." and nothing to fill in.
  - `PoseOutline({required PhotoPose pose})`: a `CustomPainter` silhouette; pose copy "Face the camera",
    "Turn your right side to the camera", "Turn your back to the camera", then "Arms a little away
    from your body, your whole body in the photo, the same light as last time."
  - `CoachCheckinCard`: the newest open request: "Coach {0} wants your check-in" with its parts and **Open**.
- [ ] **Step 1: Failing tests**:
  - screen: `only the asked parts show` (a photos+weight request shows no InBody); `Send stays off until every part is filled`;
    `taking Front shows the outline then stores a photo with pose front and the check-in id`;
    `a draft survives a rebuild of the app` (pump, fill weight, re-pump with the same prefs → weight shown);
    `InBody in a check-in opens the scan without Pro` (`ProController` not Pro); `Arabic at text scale 2.0 on 320×568: Send reachable`.
  - controller: `submit writes one check-in with linkId and requestId, shares the photos without an event, and clears the draft`
    (`expect(events.photoEvents, isEmpty)`); `offline: nothing written, draft kept`;
    `weight with body consent off turns it on first`; `a second submit for the same request → checkinAnswered`.
  - card: `shows the open request and opens /checkin`; `none when the request is answered`; `none with the gate off`.
- [ ] **Step 2: Run** the four test files — FAIL.
- [ ] **Step 3: Implement**.
- [ ] **Step 4: Run** — PASS, plus `flutter test test/screens/inbody_scan_screen_test.dart test/screens/home_screen_test.dart test/l10n`.
- [ ] **Step 5: Commit** `Client answers a check-in from one screen (coach-4 T9)`.

### Task 10: The coach's review and the new taps

**Files:**
- Create: `lib/screens/coach/coach_checkin_screen.dart`
- Modify: `lib/app_routes.dart` (`coachCheckin = '/coach/checkin'` `{'linkId', 'checkinId'}`, guarded
  `{signedIn, backupOn, coach}` around `ClientLinkGate`), `lib/services/push/push_route.dart`
  (`PushLinks` is unchanged: it routes whatever `pushRoute` returns), Arabic catalog
- Test: `test/screens/coach/coach_checkin_screen_test.dart`, `test/services/push/push_route_test.dart`,
  `test/widgets/push_links_test.dart`

**Interfaces:**
- Consumes: `ClientDataSource.whereEquals` (checkins by link), `SharedPhotos.image`, `ClientSummary`, `PushPayload`.
- Produces:
  - `CoachCheckinScreen({required ClientSummary client, required String checkinId})`: this check-in and
    the previous one of the same link (by `submittedAt`): photos by pose side by side (missing:
    "No {0} photo"), weight "{0}, {1} since {2}" in the coach's unit, each InBody value that both
    have with its change, the note; no previous: "This is Mona's first check-in."; a check-in not
    found: "This check-in isn't available." Dates `DateFormat.MMMd()` (P4).
  - `pushRoute` rows:

| Case | Pages | Notice |
|---|---|---|
| coach, `checkinSubmitted` | `coachClient {linkId, tab:'checkins'}`, `coachCheckin {linkId, checkinId: targetId}` | — |
| coach, `photosShared` | `coachClient {linkId, tab:'checkins'}` | — |
| client, `checkinRequested` / `checkinReminder`, link not `me`'s | `myCoach` | `ended` |
| client, `checkinRequested` / `checkinReminder` | `checkin {requestId: targetId}` | — |

- [ ] **Step 1: Failing tests**: screen `front and side side by side with the previous check-in's`;
  `weight shows "80.4 kg, −0.8 kg since Oct 30"`; `body fat change shows`; `first check-in line`;
  `lb coach sees lb`; route — one test per new row, `checkinSubmitted without targetId → null`;
  widget `a tapped checkinRequested cold start waits for the gate and opens the check-in screen`;
  `a checkinSubmitted banner's Open lands on the review over the client's Check-ins tab`.
- [ ] **Step 2: Run** the three test files — FAIL.
- [ ] **Step 3: Implement**.
- [ ] **Step 4: Run** — PASS, plus `flutter test test/screens/coach test/l10n`.
- [ ] **Step 5: Commit** `Coach sees a check-in beside the last one; check-in taps route (coach-4 T10)`.

### Task 11: importPlan (functions)

**Files:**
- Create: `functions/src/coach/import.ts`, `functions/src/coach/import_prompt.ts`,
  `functions/src/coach/gemini.ts`, `functions/test/coach_import.test.ts`,
  `functions/test/fixtures/import_answer.json` (a recorded model answer: three days, Arabic day names,
  one exercise the library lacks), `functions/test/fixtures/three_pages.pdf` (made by the test setup with `pdf-lib`)
- Modify: `functions/package.json` (`pdf-lib` exact), `functions/src/index.ts`, `firebase.json`
  (both sites: `/api/coach/import` → `coachImport` before `/api/coach/**`), `docs/plan/decisions.md`

**Interfaces:**
- Consumes: `parseProgram`, `ProgramPayload`, `CoachError`, `requireCoach`, the server's request shape (`Request`, `Response`).
- Produces:
  - `export const maxPdfBytes = 14 * 1024 * 1024; export const maxPages = 20; export const importAllowance = 100; export const modelDeadlineMs = 50_000;`
  - `export interface PlanReader { read(pdf: Buffer): Promise<unknown> }` — the model's JSON, or throws
    `PlanReadError` (`'timeout' | 'refused' | 'failed'`).
  - `export const formatRules: string[]` (`import_prompt.ts`, backtick strings, verbatim from the
    app's, values filled in) and `export function importPrompt(library: Exercise[]): string`.
  - `export class GeminiPlanReader implements PlanReader { constructor(o: { apiKey: string; model: string; prompt: string; fetch: typeof fetch; deadlineMs?: number }) }`
    (`gemini.ts`) — one `POST https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent`
    with header `x-goog-api-key`, `contents: [{parts: [{inline_data: {mime_type: 'application/pdf', data}}, {text: prompt}]}]`,
    `generationConfig: {responseMimeType: 'application/json', temperature: 0}`, an `AbortSignal.timeout(deadlineMs)`;
    returns `JSON.parse` of the first candidate's text.
  - `export interface ImportDeps { store: Store; reader: PlanReader | null; library: Exercise[]; now(): number; pageCount(pdf: Buffer): Promise<number | null> }`
    (`pageCount` with `PDFDocument.load(pdf, { ignoreEncryption: true })`; null when it won't load).
  - `export async function importPlan(deps: ImportDeps, coachUid: string, body: Record<string, unknown>): Promise<{ program: ProgramPayload; used: number; allowance: number }>`
    — body `{pdf: base64}`; order: reader null → 503 `importOff`; not base64 or no `%PDF-` → 400
    `notAPdf`; > `maxPdfBytes` → 413 `pdfTooLarge`; `pageCount` null → `notAPdf`, > 20 → 400
    `tooManyPages`; this month's `coaches/{uid}.usage.imports >= importAllowance` → 429 `importsUsedUp`;
    the reader: timeout → 504 `importTimedOut`, else failure → 502 `importFailed`; `{plan: false}` or
    no `days` → 422 `notAPlan`; each day gets `format: 'workout_tracker_routine'`, `version: 2`, then
    `parseProgram` (its 400 becomes 502 `importFailed`); only then a transaction counts it
    (`usage {imports: n + 1, month}`, a new month starts at 1).
  - `export async function handleImport(req: Request, deps: ImportDeps & { verifyIdToken(token: string): Promise<string | null> }): Promise<Response>`
    — `POST /api/coach/import` only; 401 `signedOut`; coach-only (403 `notAllowed`); 200
    `{program: {name, daysPerWeek, days}, used, allowance}`.
  - `index.ts`: `const geminiKey = defineSecret('GEMINI_API_KEY'); const importModel = defineString('IMPORT_MODEL', { default: '' });`
    `export const coachImport = onRequest({ region: 'europe-west1', cors: false, maxInstances: 5, memory: '1GiB', timeoutSeconds: 120, secrets: [geminiKey] }, …)` —
    `reader` null while `IMPORT_MODEL` is empty.
- [ ] **Step 1: Failing tests** (a fake reader answering the fixture; no network):
  - `a recorded answer comes back as a program of three days`
    (`assert.deepEqual(out.program.days.map((d) => d.name), ['اليوم 1: دفع', 'اليوم 2: سحب', 'اليوم 3: أرجل'])`); `used === 1`.
  - `the import counts once; a new month starts again at 1` (move `now` to 1 Dec).
  - `100 used → 429 importsUsedUp, the reader never called`.
  - `{plan:false} → 422 notAPlan and nothing counted`; `garbage days → 502 importFailed and nothing counted`;
    `timeout → 504 importTimedOut`; `not a PDF → 400 notAPdf`; `15 MB → 413 pdfTooLarge`; `21 pages → 400 tooManyPages`;
    `an encrypted PDF still counts its pages`.
  - `no IMPORT_MODEL → 503 importOff`; `no coach_access → 403 notAllowed`; `GET → 405`.
  - `the prompt names the library by muscle and carries every format rule`.
  - `GeminiPlanReader posts the PDF inline with the key header and parses the candidate` (a fake `fetch`);
    `a 429 from Gemini → failed`; `an abort → timeout`.
  - config: `both hosting sites rewrite /api/coach/import to coachImport before /api/coach/**` (in `test/cloud/firebase_config_test.dart`).
- [ ] **Step 2: Run** `npm --prefix functions test` and `flutter test test/cloud/firebase_config_test.dart` — FAIL.
- [ ] **Step 3: Implement**; `decisions.md` entries: Gemini through REST (the ruling above: no
  provider in the app, why Gemini first, 14 MB, the 50 s deadline under Hosting's 60 s, switching is
  one class) and `pdf-lib` (pure JS page count before paying for a model call).
- [ ] **Step 4: Run** both, and `npm --prefix functions run build` — PASS.
- [ ] **Step 5: Commit** `importPlan: a coach's PDF read by AI into a program (coach-4 T11)`.

### Task 12: Import a PDF in the app

**Files:**
- Create: `lib/screens/coach/import_plan_screen.dart`, `lib/state/coach_import_memory.dart`
- Modify: `lib/services/ai_routine_prompt.dart` (`static List<String> formatRules()`, used by `build`),
  `lib/services/cloud/coach_api.dart` (`importPlan`, errors), `lib/services/cloud/coach_links.dart`
  (`FakeCoachApi.importPlan`), `lib/state/coach_controller.dart`, `lib/screens/coach/send_program_sheet.dart`
  (**Import a PDF**), `lib/screens/coach/client_plan_tab.dart` ("Continue checking {0}"),
  `lib/screens/program_editor_screen.dart` (send clears the link's import memory), Arabic catalog
- Test: `test/services/ai_routine_prompt_test.dart`, `test/cloud/coach_api_test.dart`,
  `test/screens/coach/import_plan_test.dart`, `test/screens/coach/client_plan_test.dart`

**Interfaces:**
- Consumes: Task 11's route and codes; `DocumentPicker.pickDocument`, `RoutineShareImport.plan/build`,
  `SharedRoutine.fromJson`, `RoutineStore.addShared`, `RoutineFolders`, `openProgramEditor(sendTo:, draft:)`,
  `ProgramDraft`, `SendTarget`, `LibraryStore.customNamed/addCustom`.
- Produces:
  - `CoachApi.importPlan(Uint8List pdf) → Future<ImportedPlan>` (`static const importTimeout = Duration(seconds: 65)`);
    `class ImportedPlan { final String name; final int? daysPerWeek; final List<SharedRoutine> days; final int used, allowance; }`.
    New `CoachApiError`s and copy: `notAPdf` "That file isn't a PDF.", `pdfTooLarge` "That PDF is
    over 14 MB. Try a smaller copy.", `tooManyPages` "That PDF has more than 20 pages. Send the
    plan's pages only.", `notAPlan` "That PDF doesn't look like a training plan.", `importsUsedUp`
    "You've used this month's 100 PDF imports. They come back on the 1st.", `importFailed`
    "Couldn't read a plan from that PDF. Try again, or build it in the editor.", `importTimedOut`
    "That PDF took too long to read. Try a shorter one.", `importOff` → `server`.
  - `CoachController.importPlan(Uint8List pdf) → Future<ImportedPlan?>`.
  - `class CoachImportMemory { CoachImportMemory(SharedPreferences prefs); ({String name, int? daysPerWeek, List<String> dayIds})? of(String linkId); Future<void> keep(String linkId, {required String name, int? daysPerWeek, required List<String> dayIds}); Future<void> clear(String linkId); }`
    (key `coach.import.<linkId>`, this phone's own).
  - `ImportPlanScreen({required SendTarget target})`: **Choose a PDF** (checks `.pdf`, `%PDF-` and
    14 MB on the phone first), "Reading the plan… this can take up to a minute." with no cancel
    needed beyond Back, then the review: the plan's name, each day and its exercises marked
    "Matched", "New: added as your own exercise" or "Check: closest is {0}" (from
    `RoutineShareImport.plan` against the coach's library), sets × reps and rest; "{0} of {1} imports
    used this month."; **Open in the editor** builds the days into the coach's folder "For {0}"
    (≤ 40 characters, as send mode files them), `keep`s them, and opens the editor in send mode with
    `ProgramDraft(name, days: ids, daysPerWeek)`. Nothing is sent from here.
  - Plan tab: while `CoachImportMemory.of(linkId)` holds days still in the store, "Continue checking
    {0}" opens the editor on them; sending clears it.
- [ ] **Step 1: Failing tests**:
  - prompt: `the import prompt carries the app's format rules` — reads `functions/src/coach/import_prompt.ts`
    and `expect(ts, contains('`$rule`'))` for each `AiRoutinePrompt.formatRules()` line; `build still contains them`.
  - API: `importPlan posts the base64 PDF and parses days with SharedRoutine.fromJson`; each error code maps; `a 65 s silence → offline`.
  - screen (`FakeCoachApi` answering three days): `review shows matched and new names`;
    `Open in the editor makes the days in "For Mona" and opens send mode on them`
    (`expect(find.text('Send to Mona'), findsOneWidget)`); `nothing is sent` (`api.sent` empty);
    `a .txt file says "That file isn't a PDF." without a call`; `a 15 MB file is refused on the phone`;
    `importsUsedUp shows its line`; `Arabic at text scale 2.0 on 320×568: Open in the editor reachable`.
  - plan tab: `Import a PDF is in Send a program` (replaces plan 2's `no Import a PDF entry` test);
    `Continue checking shows after an import and goes after a send`.
- [ ] **Step 2: Run** the four test files — FAIL.
- [ ] **Step 3: Implement**.
- [ ] **Step 4: Run** — PASS, plus `flutter test test/screens/program_editor_send_test.dart test/l10n`.
- [ ] **Step 5: Commit** `Coach imports a PDF plan into the editor to check before sending (coach-4 T12)`.

### Task 13: Two accounts with check-ins, the manual steps, the spec note

**Files:**
- Modify: `test/coach/two_accounts_flow_test.dart` (a fourth `testWidgets`), `test/support/fake_push_server.dart`
  (the four new kinds, English copy), `test/support/fake_push_server_test.dart`, `docs/plan/manual-steps.md`
  (a "Coach check-ins, shared photos and PDF import (plan 4, 6 Nov)" section), the spec
  (a "Changed in plan 4" list after "Changed in plan 3")

**Interfaces:**
- Consumes: everything above with fakes; the `_Server` of the earlier tests plus `FakeCheckinRequests`,
  `FakeSharedPhotos`, `FakePhotoStorage`, `FakeImageShrinker`.
- Produces: `FakePushServer` mirrors Task 2's who-is-told for the four kinds (12 h window, one push per
  request, check-in and photos event).

- [ ] **Step 1: Write the test** `check-in asked, answered and reviewed; photos shared and unshared`:
  link the accounts; the coach asks for photos and weight → the client's push is tapped → the
  Check-in screen with only those parts → Front and Side taken, 80.4 kg, Send → the coach's banner
  "Mona sent their check-in" → Open → the review with both photos and the weight; a second check-in
  (79.9 kg) shows "−0.5 kg"; the client shares one more gallery photo → "Mona shared a photo";
  the client stops sharing it → gone from the coach's grid; Mona ends coaching → her photos are
  unshared on her phone and nothing is readable by the coach. Plus `the coach imports a PDF and
  sends it` with the fake API answering the fixture's three days.
- [ ] **Step 2: Run** `flutter test test/coach/two_accounts_flow_test.dart test/support/fake_push_server_test.dart` — PASS (fix what fails).
- [ ] **Step 3: Manual steps** (owner STOPs first, each a checkbox):
  1. **STOP, Gemini key:** Google AI Studio (or Google Cloud console › APIs › Generative Language API)
     in a project with billing: create an API key restricted to the Generative Language API, then
     `firebase functions:secrets:set GEMINI_API_KEY -P workout-tracker-csen1114`. Without it the
     `coachImport` deploy fails.
  2. **STOP, model:** put `IMPORT_MODEL=<the Gemini Flash model id from AI Studio's model list>` in
     `functions/.env` (the spec's Gemini 3.8 Flash); empty keeps imports off ("Couldn't …" server line).
  3. **STOP, PDF test (spec "Decided later"):** 3–5 real coach PDFs, one Arabic, one scanned, one near
     14 MB: each imports in under 50 s with the right days and exercises; write the result, and any
     provider change, in `docs/plan/decisions.md`.
  4. **STOP, Deploy:**
     `firebase deploy --only functions:coach,functions:coachImport,functions:deleteUserData,functions:coachLinkPush,functions:coachWorkoutPush,functions:coachCheckinRequestPush,functions:coachCheckinPush,functions:coachCheckinSchedule -P workout-tracker-csen1114`,
     then `firebase deploy --only firestore:rules,firestore:indexes,storage,hosting -P workout-tracker-csen1114`.
     Check Cloud Scheduler lists the `coachCheckinSchedule` job every 15 minutes in `europe-west1`
     (the deploy enables the API on Blaze), and the `checkinRequests` index is built.
  5. Two phones (coach A, client B, both on `coach_access`): A asks now for photos and weight → B's
     push opens the screen; B answers with the app closed midway (the draft comes back) → A's push
     opens the review; A sets a repeat a few minutes ahead in B's zone → B's push at that local time;
     no answer → a reminder 2 days later (or move the request's `createdAt` and the link's
     `checkinRemindAt` back in the console); B shares and unshares a gallery photo with backup off,
     then on; B ends coaching → A's grid is empty. B's phone in Arabic gets Arabic copy.
  6. A imports one of step 3's PDFs on the client page, checks it, sends it; B starts it.
- [ ] **Step 4: Spec note**: "Changed in plan 4", one line each, the list under "Spec conflicts and
  gaps this plan settles" below.
- [ ] **Step 5: Run the whole suite**: `flutter analyze`, `flutter test`, `npm --prefix functions test`,
  `npm --prefix tool/firestore_rules_test run test:emulator` — all PASS.
- [ ] **Step 6: Commit** `Coach check-ins and import: two-account flow, manual steps, spec note (coach-4 T13)`.

**Owner STOP after this plan:** steps 1–4 of the manual section, then the two-phone check (5–6)
before plan 5.

## Spec conflicts and gaps this plan settles

- §7 / "Decided later" provider: the app has no model call to reuse (Plan with AI is copy-paste;
  MCP is inbound); `importPlan` calls Gemini Flash over REST with a secret key, behind `PlanReader`,
  the model id a parameter; the PDF test picks the final one.
- §7 "PDF up to … 15 MB": 14 MB, to fit Gemini's 20 MB inline request; 20 pages counted with `pdf-lib`.
- §7/§12 `importPlan` in the `coach` function: its own `coachImport` function (memory, time, the key);
  a 50 s model deadline under Hosting's 60 s rewrite limit.
- §7 "validates it with the same decoder (`SharedRoutine.decodeAll`)": the server validates with
  `parseProgram`, the send route's twin of the decoder; the app decodes with `SharedRoutine.fromJson`.
- "Left to the builder" prompt: a TypeScript twin of `AiRoutinePrompt`'s format rules, kept equal by a Dart test.
- §12 "monthly usage reset": a month key in `coaches/{uid}.usage`, no job.
- §11 `checkinRequests` as a synced collection: function-written and read live instead; `checkins` is synced (v9).
- §11 `checkins` fields: plus `linkId` (coach reads his link's only), `submittedAt`, `weightKg`,
  `inbody`; sending body values needs the body-data cloud consent.
- §6 repeats "in the client's time zone": `profiles/{uid}.tz`; one repeat per link, on the link;
  a due time 12 h past is skipped.
- §8 reminder and "photos shared" rows belong to §6's features and ship here; photos shared reaches
  the server as a phone-written `coachEvents` doc.
- §2 "Every photo goes back to unshared" on end: done by the link trigger on the server (link ids
  repeat on a re-link) and by the phone for its own marks.
- §6 sharing "works … without the photo backup switch": backup's purge keeps shared photos.
- §10 "Clients of a Starter coach get everything coaching needs": InBody scanning in a check-in skips the Pro gate.
- §6 "camera with a pose outline": the outline shows before the system camera opens.
- §7 "Coach › Templates › Import": the editor's Save as template after an import; no Templates screen exists.
