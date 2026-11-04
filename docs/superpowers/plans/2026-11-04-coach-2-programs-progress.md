# Coach 2: Programs and live progress Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A coach sends a client a program built in the app's program editor (or from a saved
template); the client previews it and starts it, and it lands in a "From Coach Karim" folder as
their running program; the coach follows the client live: workouts this week against planned,
every workout and its sets, PRs and lift charts, body data when shared, and the current plan.

**Architecture:** Writes go through the `coach` REST function as in plan 1. `sendProgram` stores a
**pending program** at `users/{client}/coachPrograms/{id}` (outside the synced collections, so
nothing on the client's phone changes); the client's **accept** call writes the program and its
routines with new ids, tombstones the coach's earlier ones and moves the head, with the MCP sync
contract (`functions/src/mcp/routines.ts`) and `deviceId: 'coach'`; the client's own sync engine
then pulls them like any other device's writes. The coach's phone reads the client's synced
documents straight from Firestore (rules check the link) through a read-only `ClientDataSource`
over the sync document format, decodes them with `SyncCodec` into the app's own models, and runs
the existing pure stats code (`StatsService`) on them, in memory only.

**Tech Stack:** Flutter, Provider (`StreamProvider`, `ChangeNotifier`), Firestore, Cloud Functions
v2 (TypeScript, `node --test`), `@firebase/rules-unit-testing`. No new packages.

**Spec:** `docs/superpowers/specs/2026-11-03-coach-client-design.md` (§3, §5, §9 streams and the
client route, §11 coach reads, §12 `sendProgram`/`saveTemplate`, §15). Plan 1 (what exists):
`docs/superpowers/plans/2026-11-03-coach-1-foundation.md`; its rulings
(`.superpowers/sdd/2026-11-03-coach-1-foundation/progress.md`, Rulings 1–11) bind here. This is plan 2 of 5:

| Plan | Spec steps (§14) |
|---|---|
| 1 Foundation (done) | 1 profile; 2 linking, rules, streams, guard; the switch |
| **2 Programs and live progress** (this) | 3 send program; 4 coach home and client page |
| 3 Notifications | 5 FCM, tap routing, invite app links |
| 4 Check-ins, photos, AI import | 6 check-ins and shared photos; 7 PDF import |
| 5 Threads and coach tools | 8 comments and videos; 9 nutrition, paid-until, flags |

Out of scope here: pushes (the "Coach sent you…" push is an in-app card until plan 3), the
**Import a PDF** entry (plan 4; leave it out, not greyed), comments, videos, nutrition targets,
paid-until and flags (plan 5; the Clients row keeps its trailing space free for them).

## Decisions (each marked "my call" where the spec leaves it open)

- **Pending program at `users/{client}/coachPrograms/{id}`** (my call): written only by the
  function, read by the client and by the linked coach, not a synced collection, so a send changes
  nothing in the client's routines until they accept (spec §3).
- **Accept goes through the function** (my call): `POST /api/coach/programs/{id}/accept` writes
  routines, a program, tombstones and the head in one transaction under the sync contract; a phone
  write could not tombstone the coach's routines on the client's other phones atomically.
- **Wire format = routine-share JSON** (my call): a program is `{name, daysPerWeek, days}` where each
  day is `SharedRoutine.toJson()` with weights and its `program` day; the app's decoder
  (`SharedRoutine.fromJson`) shows the preview, and templates store the same object.
- **Set plans, progression rules, training maxes and per-set rests don't travel** (my call): the
  server can't check them against the phone's CHECKs; sets, reps (and range), weight, rest, RPE,
  warm-ups, supersets, time and distance do.
- **Exercises travel by library id or by name** (my call): `seed-`/`fedb-`/`again-` ids are the same
  everywhere; a coach's own exercise is matched by name among the client's own, else made once as
  the client's own exercise (the MCP rule, `resolveItems`).
- **Program `templateId` is `custom:<daysPerWeek>` or `custom`** (my call): the phone then treats it
  as the lifter's own program (editable, Days a week shown) with no app change.
- **The folder name is made by the client's app** in its language (`tr('From Coach {0}')`, at most
  40 characters) and passed to accept (my call): the server doesn't know the client's language.
- **A newer send replaces an older pending one** (my call): `sendProgram` marks the link's earlier
  pending sends `replaced`; accepting one says "Your coach sent a newer version".
- **The earlier coach program is tombstoned, not archived** (my call): an ended program with no days
  would sit in the client's list for nothing.
- **Accept is refused while a workout is in progress on this phone** (my call): sync clears a
  tombstoned routine's link from a running session (`DeletedParent.setNull`); waiting keeps the
  spec's "the switch applies from the next workout". Its sets are never touched either way.
- **After accept the client's app syncs before saying it's ready** (my call), bounded by 15 s; on a
  timeout it says the program arrives with the next sync.
- **"Not now" hides that send's Home card on this phone only** (my call); Settings › Account › Coach
  keeps showing it until it is accepted or replaced.
- **The coach doesn't read the client's head document** (my call, spec conflict noted below): the
  head holds `consent`, which §11 forbids and which plan 1 split `profiles/{uid}` off to protect. Live
  updates come instead from listeners on the newest-changed document of `sessions` and `programs`
  (`orderBy serverUpdatedAt desc limit 1`), each change followed by a `changedSince` read.
- **`ClientDataSource` is `changedSince` + `newestChange`** (my call): the coach's real one wraps a
  second `FirestoreSyncRemote` (server reads, the same document format and decoder); the test one
  wraps `FakeSyncRemote` and enforces the link rules in memory.
- **Planned workouts this week** (my call): the client's running program's `daysPerWeek`, else its
  number of days capped at 7; no running program → no "/N". Weeks follow the coach's own
  Week starts on setting; "this week" counts finished, not deleted workouts.
- **Coach views show weights in the coach's unit; the editor uses the client's** (my call): the
  client's unit reaches the cloud as a new optional `profiles/{uid}.unit` (`kg`/`lb`), mirrored by
  `AccountName` like the name.
- **The send-mode editor works on the coach's own routines** (my call): the existing editor and
  builder, unchanged in their storage; days the coach makes there are filed in the coach's folder
  "For Mona"; nothing is enrolled on the coach's phone; the last days sent to a link are remembered
  on the coach's phone so **Send a new version** opens on them.
- **Limits** (my call): at most 28 days a program, 256 KB a request body, 100 templates a coach.
- **The client page uses tabs at every width**, content at most 960 px wide (my call): one layout
  to test; plan 5's web reuse can split it later.

## Global Constraints

- Everything in plan 1's Global Constraints still holds (`tr()` with Arabic in the same task;
  `PositionedDirectional`/`EdgeInsetsDirectional`; no whole-file `dart format`; region
  `europe-west1`; offline calls fail within 15 s with a line, never an endless spinner).
- Nothing coach-related shows unless `CoachGate.enabled` (fleet switch **and** allow-list, for
  coach and client alike: Ruling 7). In-app paths say "Settings › Account › Coach" / "Clients" (Ruling 8).
- Coaches never write under `users/{client}`; the function writes there only as `deviceId: 'coach'`,
  every document `stamped()` past the version it replaces, the head's `lastWriteAt` moved with it,
  tombstones bookkeeping-only and final (`functions/src/mcp/routines.ts`).
- Coach reads (spec §11): `sessions`, `sets`, `routines`, `programs`, `exercises`, `goals`,
  `coachPrograms` while the link is active; `measurements` only with `scopes.body`; never `devices`,
  `meta`, `photos` or the head. Nothing is cached on the coach's phone beyond memory.
- Finished sessions and their sets are never written by any coach path.
- Error mapping (Ruling 6 extended): a server `notFound` on accept is `programGone`; unknown codes are
  `server`; a 401 without our code is `signedOut`.
- New `CoachApiError` copy (exact): `notLinked` "You no longer coach this client.", `backupOff`
  "Their Back up & sync is off, so nothing can reach their phone. Ask them to turn it on.",
  `invalidProgram` "This program can't be sent. Every day needs at least one exercise.",
  `programReplaced` "Your coach sent a newer version. Open that one instead.", `programGone`
  "This program isn't available any more.", `tooManyTemplates` "You have 100 templates. Delete one
  to save another."
- Run `flutter analyze` and the task's tests after each task; `flutter test`,
  `npm --prefix functions test` and `npm --prefix tool/firestore_rules_test run test:emulator` at the end.

## Review Focus

1. **The client accepts while a workout is running** (on this phone): the button is off with
   "Finish your workout first. The new version starts with your next one."; nothing is written.
   Test in Task 12.
2. **A second version after the client edited, copied or deleted the first one's routines**: the
   deleted one stays deleted, the edited one is replaced (the old copy is in Recently deleted), the
   copy and the client's own routines are untouched, no set changes. Tests in Task 2 and Task 13.
3. **The link ends or body sharing turns off while the coach has the client open**: the page goes
   back to Clients with "You no longer coach this client." (or the Body tab says it isn't shared),
   never a permission error. Tests in Task 6, Task 8 and Task 9.
4. **The coach is offline** on the client page or on Send: the last data stays with "Offline:
   showing what loaded before."; Send fails within 15 s with the offline line and sends nothing.
   Tests in Task 6 and Task 10.
5. **A coach's own exercise in a program** (not in the client's library): it becomes one exercise of
   the client's own, reused by the next version, never a duplicate per day. Test in Task 2.

---

### Task 1: sendProgram and templates (functions)

**Files:**
- Create: `functions/src/coach/programs.ts`, `functions/src/coach/templates.ts`, `functions/test/coach_programs.test.ts`
- Modify: `functions/src/coach/server.ts` (routes; `CoachDeps.library: Exercise[]`),
  `functions/src/index.ts` (pass the bundled `library` it already loads for `mcp`),
  `functions/src/coach/links.ts` (`cleanUpCoachData` also deletes `coaches/{uid}/templates/*`),
  `functions/src/mcp/routines.ts` (export what the coach reuses), `functions/test/coach.test.ts`
  (deps gain `library: seedExercises`), `functions/test/cleanup.test.ts`

**Interfaces:**
- Consumes: `Account`, `resolveItems`, `routineName`, `ItemInput`, `ToolError` (routines.ts);
  `requireCoach`, `parseBody`, `CoachError` (server.ts / invites.ts); `serverTime`.
- Produces:
  - `export interface ProgramPayload { name: string; daysPerWeek: number | null; days: Data[] }`
  - `export function parseProgram(body: Record<string, unknown>, library: Exercise[]): ProgramPayload`
    — 400 `invalidProgram` unless: name passes `routineName`; `daysPerWeek` absent/null or an int 1–7;
    `days` 1–28 objects each with `format == 'workout_tracker_routine'`, a name, and exercises that
    `resolveItems(itemInputs(day), library)` accepts. Each day resolves against the library plus the
    new exercises of the days before it.
  - `export function itemInputs(day: Data): ItemInput[]` — routine-share keys to `ItemInput`
    (`id` becomes `exercise_id` only for a library id, `SyncSchema.isLibraryExerciseId`'s three
    prefixes); `set_plan`, `progression`, `training_max_kg`, `set_rest_seconds`, `next_rest_seconds` dropped.
  - `export async function sendProgram(store: Store, coachUid: string, clientUid: string, payload: ProgramPayload, now: number): Promise<{ id: string }>`
    — 403 `notLinked` unless `coachLinks/{coach}_{client}` is active; 409 `backupOff` when
    `new Account(store, clientUid).requireBackup()` throws; writes
    `users/{client}/coachPrograms/{uuid}` `{linkId, coachUid, coachName, name, daysPerWeek, days, status:'pending', update, sentAt: serverTime}`
    (`coachName` from `profiles/{coach}.name`, `update` = the link has an `accepted` send) and marks
    the link's other `pending` sends `status:'replaced'`.
  - `export const maxTemplates = 100;` `saveTemplate(store, coachUid, id: string | undefined, payload): Promise<{ id: string }>`
    (writes `coaches/{coach}/templates/{id}` `{name, daysPerWeek, days, updatedAt: serverTime}`; a new
    101st → 409 `tooManyTemplates`), `deleteTemplate(store, coachUid, id): Promise<void>` (a missing one is fine).
  - Routes (all need `coach_access`, Ruling 1; body over 256 000 bytes → 400 `invalidProgram`):
    `POST /api/coach/clients/{clientUid}/programs` → 201 `{id}`;
    `POST /api/coach/templates` `{id?, ...payload}` → 201 `{id}`;
    `POST /api/coach/templates/{id}/delete` → 200 `{}`.
  - routines.ts: `put(t, path, data, previous, now, device = deviceId)`,
    `touchHead(t, account, device = deviceId)`, `tombstone(t, path, current, now, device = deviceId)`
    and `newExercises`, `exerciseDoc`, `foldersOf`, `folderName` exported; MCP behaviour unchanged.

- [ ] **Step 1: Failing tests** in `functions/test/coach_programs.test.ts` (MemoryStore; a seeded
  active link `coach1_client1`, `profiles/coach1 {name:'Karim'}`, client head with backup consent):
  - `send stores a pending program and nothing under routines`:
    `assert.equal(doc.status, 'pending'); assert.equal(doc.coachName, 'Karim'); assert.equal(doc.linkId, 'coach1_client1'); assert.equal([...store.docs.keys()].filter((k) => k.includes('/routines/')).length, 0)`
  - `a second send replaces the first`: first `status === 'replaced'`, second `pending`, `update === false`.
  - `send after an accepted one is an update` (`update === true`).
  - `no link → 403 notLinked`; `ended link → 403 notLinked`; `client backup off → 409 backupOff`;
    `no coach_access → 403 notAllowed`.
  - `invalidProgram for`: empty `days`, 29 days, a day with no exercises, `daysPerWeek: 8`, an unknown
    exercise without `muscle_group`, a 256 001-byte body.
  - `itemInputs keeps a library id and drops a custom one`:
    `assert.deepEqual(itemInputs(day).map((i) => i.exercise_id), ['seed-bench-press', undefined])`.
  - `templates: save, overwrite by id, 101st → 409 tooManyTemplates, delete`; `cleanup deletes templates`.
- [ ] **Step 2: Run** `npm --prefix functions test` — FAIL.
- [ ] **Step 3: Implement** `programs.ts`, `templates.ts`, the routes and the routines.ts exports.
- [ ] **Step 4: Run** `npm --prefix functions test` (MCP tests stay green) and `npm --prefix functions run build` — PASS.
- [ ] **Step 5: Commit** `Coach: sendProgram and templates (coach-2 T1)`.

### Task 2: Accepting a program (functions)

**Files:**
- Modify: `functions/src/coach/programs.ts`, `functions/src/coach/server.ts`, `functions/test/coach_programs.test.ts`
- Create: `test/fixtures/coach_program.json` (written by the test with `UPDATE_FIXTURES=1`, as `mcp_routine.json` is)

**Interfaces:**
- Consumes: Task 1's payload, `put`/`touchHead`/`tombstone`/`newExercises`/`exerciseDoc`, `itemDocs`, `folderName`.
- Produces:
  - `export const coachDevice = 'coach';`
  - `export async function acceptProgram(store: Store, clientUid: string, id: string, folder: unknown, library: Exercise[], now: number): Promise<{ programId: string; updated: string[]; added: string[] }>`
  - Route `POST /api/coach/programs/{id}/accept` `{folder}` (caller is the client; no `coach_access`
    needed, Ruling 1) → 200 with that object. Errors: unknown id → 404 `notFound`; `replaced` → 410
    `replaced`; link not active → 403 `notLinked`; backup off → 409 `backupOff`; a folder `folderName`
    refuses → 400 `badRequest`.
  - Writes, in one transaction after every read: new exercises; `programs/{new}`
    `{templateId, name, startedAt: now, archivedAt: null, coachLinkId, coachProgramId: id}`; each day
    `routines/{new}` `{name, createdAt: now, position: i, folder, programId, programDay: i, items: itemDocs(items), coachLinkId, coachProgramId: id}`
    (fresh item ids); a tombstone for every live routine and program whose `coachLinkId` is this
    link; `archivedAt: now` on every other running program; the send `{status:'accepted', acceptedAt: serverTime, result}`;
    the head moved — all with `deviceId: 'coach'`. `updated` = new day names equal (case-insensitive)
    to a tombstoned routine's; `added` = the rest. An `accepted` send returns its stored `result`
    and writes nothing.

- [ ] **Step 1: Failing tests** (same file):
  - `accept writes the program and its days under new ids, stamped as the coach`: every written
    `routines`/`programs`/`exercises` doc has `deviceId === 'coach'`, `deleted === false`,
    `updatedAt >= t0`, `serverUpdatedAt` a server time; `head.lastWriteAt` moved and
    `lastWriteDevice === 'coach'`; `days.map(d => d.programDay)` is `[0, 1, 2]`; folder `'From Coach Karim'`;
    `program.templateId === 'custom:3'`.
  - `accept makes it the only running program` (the client's own running program gets `archivedAt === t0`).
  - `a new version tombstones the first version's routines and program`: tombstones have exactly the
    four bookkeeping keys; `assert.deepEqual(out.updated, ['Push A']); assert.deepEqual(out.added, ['Legs'])`.
  - `a routine the client deleted stays the tombstone it was` (its `updatedAt` unchanged).
  - `the client's own routines and a copy without coachLinkId are untouched` (deep-equal before/after).
  - `sessions and sets are never written` (deep-equal before/after).
  - `a coach's own exercise is made once across days and reused by the next version`:
    exactly one `exercises` doc named `Banded Face Pull` after two accepts.
  - `accept twice returns the same programId and writes nothing more` (store snapshot equal).
  - `replaced → 410`, `ended link → 403 notLinked`, `another client's id → 404`, `41-character folder → 400`.
  - `the fixture matches what accept writes` (shape compare, as `mcp.test.ts` does).
- [ ] **Step 2: Run** `npm --prefix functions test` — FAIL.
- [ ] **Step 3: Implement** `acceptProgram` and the route; generate the fixture with
  `UPDATE_FIXTURES=1 npm --prefix functions test`.
- [ ] **Step 4: Run** `npm --prefix functions test` — PASS.
- [ ] **Step 5: Commit** `Coach: accept a program with new ids and final tombstones (coach-2 T2)`.

### Task 3: Rules for the coach's reads, sends and templates

**Files:**
- Modify: `firestore.rules`, `firestore.indexes.json`, `tool/firestore_rules_test/rules.test.mjs`,
  `test/cloud/firebase_config_test.dart` (only if its allow-line check needs the new helper names)

**Interfaces:**
- Produces (rules helpers): `function coachOf(client)` (`request.auth != null && activeLink(request.auth.uid, client)`),
  `function coachReadable(collection)` (the six collections of §11 above), `function bodyShared(client)`
  (the link's `scopes.body == true`). Every `allow` still starts with `isOwner(...)` (firebase_config_test).
  - `users/{userId}/{collection}/{docId}` read: owner as now, `|| coachOf(userId) && (coachReadable(collection) || collection == 'measurements' && bodyShared(userId))`.
  - `match /users/{userId}/coachPrograms/{id} { allow read: if isOwner(userId) || coachOf(userId); }` (writes: Admin only).
  - `match /coaches/{uid}/templates/{id} { allow read: if isOwner(uid); allow write: if false; }`.
  - `validProfile`: `unit` joins `hasOnly`, and must be `'kg'` or `'lb'` when present (Task 10 writes it).
  - Index: `coachPrograms` (COLLECTION) `linkId ASC, sentAt DESC` (the coach's "latest sent").

- [ ] **Step 1: Failing rules tests** (replace "still reads and writes nothing there (plan 2 adds the reads)"):
  - `an active coach gets and lists sessions, sets, routines, programs, exercises, goals and coachPrograms`,
    including the cursor query `where serverUpdatedAt > t orderBy serverUpdatedAt, documentId` and
    `orderBy serverUpdatedAt desc limit 1`.
  - `measurements only with scopes.body; not after the client turns it off`.
  - `never the head, devices, meta or photos`; `nothing after the link ends`; `a stranger and a coach
    of someone else read nothing`; `the coach writes nothing under users/{client}` (set, update, delete,
    a tombstone, a coachPrograms doc).
  - `the client reads its coachPrograms and can't write them`; `templates: owner reads, nobody writes,
    another coach can't read`; `profiles: unit 'lb' ok, 'stone' refused`.
- [ ] **Step 2: Run** `npm --prefix tool/firestore_rules_test run test:emulator` — FAIL.
- [ ] **Step 3: Implement** the rules and the index.
- [ ] **Step 4: Run** the emulator tests and `flutter test test/cloud/firebase_config_test.dart` — PASS.
- [ ] **Step 5: Commit** `Rules: coach reads of a client's data, sends and templates (coach-2 T3)`.

### Task 4: Program payload and the app's API calls

**Files:**
- Create: `lib/models/coach_program.dart`
- Modify: `lib/services/cloud/coach_api.dart`, `lib/services/cloud/coach_links.dart` (`FakeCoachApi`),
  `lib/state/client_coach_controller.dart` (`messageFor`, copy in Global Constraints), Arabic catalog
- Test: `test/models/coach_program_test.dart`, `test/cloud/coach_api_test.dart`, `test/cloud/fake_coach_api_test.dart`

**Interfaces:**
- Consumes: Task 1–2 routes and codes; `SharedRoutine`, `SharedProgramDay`; `FakeSyncRemote.seed/seedHead`.
- Produces:
  - `class CoachProgramPayload { final String name; final int? daysPerWeek; final List<SharedRoutine> days; Map<String, Object?> toJson(); factory CoachProgramPayload.fromJson(Map<String, Object?>); factory CoachProgramPayload.fromRoutines({required String name, int? daysPerWeek, required List<(Routine, List<RoutineExercise>)> days, required Map<String, Exercise> library}); }`
    — `fromRoutines` uses `SharedRoutine.of(..., includeWeights: true, program: SharedProgramDay(name: name, day: i, daysPerWeek: daysPerWeek))`;
    `fromJson` throws `FormatException` on anything `SharedRoutine.fromJson` refuses.
  - `enum PendingStatus { pending, accepted, replaced }`;
    `class PendingProgram { id, linkId, coachUid, coachName, CoachProgramPayload program, PendingStatus status, bool update, DateTime sentAt; factory fromJson(String id, Map<String, Object?>) }`.
  - `class AcceptedProgram { final String programId; final List<String> updated, added; }`;
    `class CoachTemplate { final String id; final CoachProgramPayload program; final DateTime updatedAt; }`;
    `class SendTarget { final String linkId, clientUid, clientName; final WeightUnit unit; }`.
  - `CoachApiError` gains `notLinked, backupOff, invalidProgram, programReplaced, programGone, tooManyTemplates`
    (server `replaced` → `programReplaced`; `notFound` on accept → `programGone`).
  - `CoachApi`: `Future<String> sendProgram(String clientUid, CoachProgramPayload p)`,
    `Future<AcceptedProgram> acceptProgram(String id, {required String folder})`,
    `Future<String> saveTemplate(CoachProgramPayload p, {String? id})`, `Future<void> deleteTemplate(String id)`.
  - `FakeCoachApi` gains optional `FakeCoachPrograms? programs`, `FakeCoachTemplates? templates` (Task 5)
    and `FakeSyncRemote? remote`: send/save/delete mirror Task 1's checks; `acceptProgram` writes the
    same documents as Task 2 into `remote` for the client (seeded with `deviceId: 'coach'`, items in
    the sync format, earlier coach routines tombstoned, head `lastWriteAt` moved) so the client's own
    sync engine pulls them. For tests it records `List<({String clientUid, CoachProgramPayload program})> sent`,
    `List<String> accepted` (send ids) and `List<CoachProgramPayload> savedTemplates`.

- [ ] **Step 1: Failing tests**:
  - model: `fromRoutines then toJson then fromJson keeps names, order, weights and days a week`;
    `each day carries program {name, day, days_per_week}`; `fromJson of a day without exercises throws`.
  - API (`MockClient`): `sendProgram posts /api/coach/clients/c1/programs with the payload and returns the id`;
    `acceptProgram posts {folder} and parses updated/added`; `replaced → programReplaced`;
    `notFound on accept → programGone`; `notLinked`, `backupOff`, `invalidProgram`, `tooManyTemplates` map;
    `timeout → offline`.
  - fake: `accept seeds routines and a program for the client as deviceId coach, and moves the head`;
    `a second accept tombstones the first version's routines`; `accepting a replaced send → programReplaced`.
- [ ] **Step 2: Run** `flutter test test/models/coach_program_test.dart test/cloud/coach_api_test.dart test/cloud/fake_coach_api_test.dart` — FAIL.
- [ ] **Step 3: Implement**; add the six lines to `messageFor` with Arabic.
- [ ] **Step 4: Run** the three files and `flutter test test/l10n` — PASS.
- [ ] **Step 5: Commit** `Coach API: send, accept and templates in the app (coach-2 T4)`.

### Task 5: Pending programs and templates, live

**Files:**
- Create: `lib/services/cloud/coach_programs.dart` (interfaces, Firestore, fakes)
- Modify: `lib/state/coach_streams.dart` (`pendingProgramsStream`; make `_follow` public as
  `followCoachAccount`), `lib/main.dart` (`appProviders` gains `CoachPrograms? coachPrograms`,
  `CoachTemplates? coachTemplates`, and `StreamProvider<List<PendingProgram>>(initialData: const [])`),
  `test/support/harness.dart` (`pumpApp` passes both)
- Test: `test/state/pending_programs_stream_test.dart`, `test/cloud/coach_programs_test.dart`

**Interfaces:**
- Consumes: `PendingProgram`, `CoachTemplate` (Task 4); `CoachGate`, `AccountController`.
- Produces:
  - `abstract interface class CoachPrograms { Stream<List<PendingProgram>> pendingFor(String clientUid); Stream<PendingProgram?> latestSent(String clientUid, String linkId); }`
    — Firestore: `users/{client}/coachPrograms where status == 'pending'` (newest `sentAt` first,
    sorted in the app) and `where linkId == x orderBy sentAt desc limit 1`; documents that don't
    parse are skipped and logged, as `FirestoreCoachLinks.parseLinks` does.
  - `abstract interface class CoachTemplates { Stream<List<CoachTemplate>> of(String coachUid); }` (`coaches/{uid}/templates`, newest first).
  - `FakeCoachPrograms` (`put(String clientUid, PendingProgram)`, `operator [](String id)`) and `FakeCoachTemplates`, live like `FakeCoachLinks`.
  - `Stream<List<PendingProgram>> pendingProgramsStream({required AccountController account, required CoachGate gate, required CoachPrograms programs})`
    — follows the signed-in uid as `myCoachStream` does: `[]` at once on sign-out or gate off, before
    the listener is cancelled; resubscribes with `Backoff` after an error.

- [ ] **Step 1: Failing tests**: `pending sends of the signed-in client, newest first`; `an accepted or
  replaced send leaves the list live`; `gate off → []`; `sign-out → [] before the fake listener is
  cancelled`; `a stream error recovers on the next event`; Firestore parsing `skips a document without days`.
- [ ] **Step 2: Run** `flutter test test/state/pending_programs_stream_test.dart test/cloud/coach_programs_test.dart` — FAIL.
- [ ] **Step 3: Implement** (the `latestSent` query's index is Task 3's).
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `Pending programs and templates, live (coach-2 T5)`.

### Task 6: Reading a client's data on the coach's phone

**Files:**
- Create: `lib/services/cloud/client_data.dart` (source interface, Firestore, fake, decoder),
  `lib/state/client_data_store.dart`
- Modify: `lib/services/cloud/fake_sync_remote.dart` (`newestChange`), `lib/main.dart`
  (`appProviders` gains `ClientDataSource? clientData`; provide `ClientDataStore`), `test/support/harness.dart`
- Test: `test/cloud/client_data_test.dart`, `test/state/client_data_store_test.dart`

**Interfaces:**
- Consumes: `SyncRemote.changedSince`, `RemotePage`, `PageToken`, `RemoteDoc`, `SyncCodec`,
  `SyncSchema`, `SyncRemoteException`; the models' `fromMap`; `FakeCoachLinks` (rules in the fake);
  `followCoachAccount` (Task 5).
- Produces:
  - `enum ClientCollection { sessions, sets, routines, programs, exercises, goals, measurements }` (`.collection` = the Firestore name).
  - `abstract interface class ClientDataSource { Future<RemotePage> changedSince(String clientUid, String collection, {required int sinceMicros, PageToken? after, required int limit}); Stream<int?> newestChange(String clientUid, String collection); }`
    — `newestChange` emits the newest document's `serverUpdatedAt` (µs, null when empty) now and on
    every change; it fails with `SyncRemoteException` and ends.
  - `class FirestoreClientData implements ClientDataSource` (its own `FirestoreSyncRemote` for
    `changedSince`; `orderBy('serverUpdatedAt', descending: true).limit(1).snapshots()` for `newestChange`).
  - `class FakeClientData implements ClientDataSource { FakeClientData(FakeSyncRemote remote, {required FakeCoachLinks links, required String? Function() coachUid}); }`
    — `permissionDenied` unless the caller's link to the client is active, and for `measurements`
    unless `shareBody`; it re-checks when the links change.
  - `FakeSyncRemote.newestChange(String uid, String collection)`, fired by `commit`, `seed` and `hardDelete`.
  - `class ClientSnapshot { List<WorkoutSession> sessions; Map<String, List<SetEntry>> setsBySession; List<Routine> routines; Map<String, List<RoutineExercise>> itemsByRoutine; List<Program> programs; Map<String, Exercise> exercises; Map<String, String> exerciseNames; List<Goal> goals; List<BodyMeasurement> measurements; Set<String> fromCoach; bool bodyHidden; }`
    — decoded with `SyncCodec.fromRemote` → `fieldsToRow` (+`id`) → the model's `fromMap`
    (`fieldsToChildRows` for routine items); a missing optional column takes the model's default
    (`duration_seconds` 0); a document that still won't decode is skipped and logged; tombstones
    remove; `exerciseNames` from the copied `exerciseName` fields; `fromCoach` = routine and program
    ids whose raw document has a `coachLinkId`.
  - `enum ClientFeedState { loading, ready, offline, ended }`.
  - `class ClientFeed extends ChangeNotifier { ClientSnapshot get data; ClientFeedState get state; Future<void> refresh(); void release(); }`
  - `class ClientDataStore { ClientDataStore({required ClientDataSource source, required AccountController account, required CoachGate gate}); ClientFeed watch(String clientUid, Set<ClientCollection> needs); }`
    — one feed per client, shared and reference-counted (each `watch` needs a `release`); loads each
    needed collection from its own cursor in pages of 500; listens to `newestChange` of `sessions`
    and `programs` and, on each change, reads every loaded collection since its cursor. A
    `permissionDenied` on `measurements` sets `bodyHidden`; on `sessions`, `ended`; a network error
    keeps the data and sets `offline` until the next good read. Everything is dropped when the
    followed account changes or the gate goes off.

- [ ] **Step 1: Failing tests** (`FakeSyncRemote` seeded with the documents a phone pushes):
  - decoder: `a finished session with three sets decodes into WorkoutSession and SetEntry`
    (`expect(s.sessions.single.finishedAt, isNotNull); expect(s.setsBySession[id]!.map((e) => e.actualWeight), [80, 80, 82.5])`);
    `a routine with items decodes in order`; `a tombstone removes the session`; `a document with a
    wrong type is skipped, the rest kept`; `coachLinkId marks fromCoach`.
  - store: `watch loads only what it needs` (`remote.queries` counts per collection);
    `a new finished session shows without a refresh` (seed, then `expect(feed.data.sessions, hasLength(2))`);
    `two watches share one feed and one listener`; `body off → bodyHidden, sessions still load`;
    `the link ends → ended`; `offline → offline with the last data kept, ready again after`;
    `sign-out drops every feed`.
- [ ] **Step 2: Run** `flutter test test/cloud/client_data_test.dart test/state/client_data_store_test.dart` — FAIL.
- [ ] **Step 3: Implement**.
- [ ] **Step 4: Run** — PASS, plus `flutter test test/cloud/sync/fake_sync_remote_test.dart`.
- [ ] **Step 5: Commit** `Coach reads a client's synced data, live, in memory (coach-2 T6)`.

### Task 7: The week at a glance on Clients

**Files:**
- Create: `lib/services/coach/client_stats.dart`, `lib/widgets/client_week_line.dart`
- Modify: `lib/screens/coach/clients_screen.dart` (the line under the name; the row opens the client
  page once Task 8 adds the route, a no-op here), Arabic catalog
- Test: `test/services/coach/client_stats_test.dart`, `test/screens/coach/clients_screen_test.dart`

**Interfaces:**
- Consumes: `ClientSnapshot`, `ClientDataStore` (Task 6), `StatsService`, `SettingsController.weekStart`, `relativeDay`.
- Produces:
  - `class ClientWeek { final int done; final int? planned; final DateTime? lastWorkout; }`
  - `abstract final class ClientStats { static ClientWeek week(ClientSnapshot s, DateTime now, {required int firstWeekday}); static ClientProgramView? currentProgram(ClientSnapshot s); static PrSummary records(ClientSnapshot s); static List<OneRepMaxPoint> liftSeries(ClientSnapshot s, String exerciseId); static String exerciseName(ClientSnapshot s, String id, Exercise? Function(String id) library); }`
  - `class ClientProgramView { final Program program; final List<Routine> days; final bool fromCoach; }`
  - `class ClientWeekLine extends StatelessWidget { const ClientWeekLine({required String clientUid}); }`
    — watches `{sessions, programs, routines}`; copy: "{0}/{1} workouts this week" / "{0} workouts
    this week" (plural through `plural`), then " · Last workout {0}" with `relativeDay`, or "No
    workouts yet"; nothing while loading.
- `week` rules: finished (`finishedAt != null`), not deleted, `date` in the week from
  `StatsService.startOfWeek(now, firstWeekday:)`; `planned` = `daysPerWeek` of the running program
  else `min(days, 7)`; `lastWorkout` = newest finished date.

- [ ] **Step 1: Failing tests**: stats `two this week of a custom:4 program → done 2, planned 4`;
  `no running program → planned null`; `a starter program of 5 days → planned 5`, `of 9 days → 7`;
  `a deleted or unfinished workout doesn't count`; `a workout last Sunday with weeks starting Saturday
  counts this week`; screen `the row shows "2/4 workouts this week · Last workout Yesterday"`,
  `a new finished workout updates the line live`, `Arabic at text scale 2.0 on 320×568: the row doesn't overflow`.
- [ ] **Step 2: Run** `flutter test test/services/coach/client_stats_test.dart test/screens/coach/clients_screen_test.dart` — FAIL.
- [ ] **Step 3: Implement**; the row keeps its trailing area for plan 5's flag and paid-until.
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `Clients: workouts this week against planned, last workout (coach-2 T7)`.

### Task 8: The client page and its Workouts

**Files:**
- Create: `lib/screens/coach/client_screen.dart`, `lib/screens/coach/client_workouts_tab.dart`,
  `lib/screens/coach/client_workout_screen.dart`
- Modify: `lib/widgets/route_guard.dart` (`ClientLinkGate`), `lib/app_routes.dart`
  (`coachClient = '/coach/client'`, `{'linkId': String}`, `guarded({signedIn, backupOn, coach})` around
  `ClientLinkGate`; table row), `lib/screens/coach/clients_screen.dart` (a row tap opens it), Arabic catalog
- Test: `test/screens/coach/client_screen_test.dart`, `test/widgets/client_link_gate_test.dart`

**Interfaces:**
- Consumes: `List<ClientSummary>?` provider (null = loading, Ruling 11), `ClientDataStore`,
  `ClientStats`, `ProfileAvatar`, `ContactButtons`, `LibraryStore.find`, `SettingsController.unit`.
- Produces:
  - `Future<void> openClient(BuildContext context, String linkId)` (pushes `AppRoutes.coachClient`).
  - `class ClientLinkGate extends StatelessWidget { const ClientLinkGate({required String linkId, required Widget Function(BuildContext, ClientSummary) builder}); }`
    — null list: a spinner; no active link with that id (at open, or later): replaces the route with
    Clients and shows the snack "You no longer coach this client."
  - `class ClientScreen extends StatefulWidget { const ClientScreen({required ClientSummary client}); static const maxWidth = 960.0; }`
    — header: avatar, name, `ContactButtons`; tabs **Workouts**, **Progress**, **Body**, **Plan**
    (Tasks 9 and 11 fill the last three; placeholders here); an `offline` feed shows "Offline:
    showing what loaded before." above the tabs.
  - Workouts: an unfinished session first as "Training now · started 18:05"; then finished ones,
    newest first: name (routine name, else "Workout"), `relativeDay` and time, set count
    (`StatsService.setCount`), volume (`StatsService.totalVolume`, plain rules) in the coach's unit.
    Tap → `ClientWorkoutScreen(clientUid, sessionId)` (a page route): the date, duration, notes, then
    each exercise in order with its sets: "Warm-up · 40 kg × 10", "Set 1 · 80 kg × 8 @8", a hold
    "Set 1 · 45 s", a run "Set 1 · 2 000 m in 600 s", names through `ClientStats.exerciseName`.

- [ ] **Step 1: Failing tests**: gate `null list shows progress`, `unknown link id lands on Clients with
  "You no longer coach this client."`, `the link ending while open does the same, with no exception`;
  page `shows the client's name, photo and WhatsApp`, `lists finished workouts newest first with sets
  and volume in lb for a lb coach`, `a workout finished on the client's phone appears without
  reopening`, `Training now shows an unfinished workout`, `the workout page shows warm-ups and sets in
  order`, `offline keeps the list with the offline line`, `Arabic at text scale 2.0 on 320×568`,
  `at 1280×800 the content is at most 960 wide`.
- [ ] **Step 2: Run** `flutter test test/screens/coach/client_screen_test.dart test/widgets/client_link_gate_test.dart` — FAIL.
- [ ] **Step 3: Implement**; the screen holds one `ClientFeed` (`watch` in `initState`, `release` in `dispose`).
- [ ] **Step 4: Run** — PASS, plus `flutter test test/l10n`.
- [ ] **Step 5: Commit** `Client page: header, contact and live workouts (coach-2 T8)`.

### Task 9: Progress and Body

**Files:**
- Create: `lib/screens/coach/client_progress_tab.dart`, `lib/screens/coach/client_body_tab.dart`
- Modify: `lib/screens/coach/client_screen.dart`, `lib/services/coach/client_stats.dart`
  (`static Map<MeasurementKind, List<BodyMeasurement>> body(ClientSnapshot s)`, oldest first), Arabic catalog
- Test: `test/screens/coach/client_progress_test.dart`

**Interfaces:**
- Consumes: `ClientStats.records/liftSeries/body`, `LiftPicker`, `RangedSparkLine`, `ChartRange`, `CoachLink.shareBody`.
- Produces: **Progress**: "Personal records" (each lift by best e1RM: name, "e1RM {0}", "Heaviest {0}",
  the date), then a lift chart: `LiftPicker` over the lifts with records (the top one first), a
  `RangedSparkLine` of `liftSeries` over the chart's default range; no Pro gate (spec §14 cut line).
  **Body**: when `!link.shareBody` or `bodyHidden`: "{0} hasn't shared body data." Otherwise the
  body-weight chart and, for each other kind with values, its latest value and the change since the
  one before ("Skeletal muscle 32.1 kg (+0.4)"); "No body data yet." when there are none.

- [ ] **Step 1: Failing tests**: `records list the top lift by e1RM from 100 kg × 2`
  (`expect(find.textContaining(WeightUnit.kg.format(StatsService.estimatedOneRepMax(100, 2))), findsOneWidget)`); `picking another lift redraws
  its chart`; `body off shows "Mona hasn't shared body data." and reads no measurements`
  (`remote.queries` for `measurements` is 0); `turning body off while open switches to that line
  without an error`; `InBody values show the change since the last scan`; `no workouts: "No records yet."`.
- [ ] **Step 2: Run** `flutter test test/screens/coach/client_progress_test.dart` — FAIL.
- [ ] **Step 3: Implement**; the Body tab watches `measurements` only while `shareBody` is on.
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `Client page: PRs, lift charts and body data (coach-2 T9)`.

### Task 10: The program editor in send mode, in the client's unit

**Files:**
- Create: `lib/state/coach_send_memory.dart`
- Modify: `lib/screens/program_editor_screen.dart` (`sendTo`), `lib/screens/routine_builder_screen.dart`
  (`WeightUnit? unit`), `lib/app_routes.dart` (`programEditor` gains `'sendTo': SendTarget?`,
  `routineBuilder` gains `'unit': WeightUnit?`; table rows), `lib/state/coach_controller.dart`,
  `lib/models/public_profile.dart`, `lib/services/cloud/public_profiles.dart` (`saveUnit`, fake checks
  `kg`/`lb`), `lib/state/account_name.dart` (mirrors `settings.unit`), Arabic catalog
- Test: `test/screens/program_editor_send_test.dart`, `test/state/coach_controller_test.dart`,
  `test/state/account_name_test.dart`, `test/models/public_profile_test.dart`

**Interfaces:**
- Consumes: `CoachProgramPayload.fromRoutines`, `SendTarget`, `CoachApi.sendProgram/saveTemplate` (Task 4);
  `RoutineStore.moveToFolder`; Task 3's `unit` rule.
- Produces:
  - `PublicProfile.unit` (`WeightUnit?`, stored `'kg'`/`'lb'`); `PublicProfiles.saveUnit(String uid, WeightUnit unit)`.
  - `CoachController`: `Future<String?> sendProgram(String clientUid, CoachProgramPayload p)`,
    `Future<String?> saveTemplate(CoachProgramPayload p, {String? id})`, `Future<bool> deleteTemplate(String id)`.
  - `class CoachSendMemory { CoachSendMemory(SharedPreferences prefs); ({String name, int? daysPerWeek, List<String> dayIds})? lastSent(String linkId); Future<void> remember(String linkId, {required String name, int? daysPerWeek, required List<String> dayIds}); }`
    (key `coach.sent.<linkId>`: this phone's own, no `PreferencePolicy` group claims it).
  - `ProgramEditorScreen({Program? program, ProgramDraft? draft, SendTarget? sendTo})`;
    `openProgramEditor(context, {..., SendTarget? sendTo})`. In send mode: title "Program for {0}";
    opens on `lastSent` days still in the store, else empty with the name "Program for {0}"; the bar's
    button is "Send to {0}" and calls `sendProgram`; an app-bar action **Save as template**; no draft
    kept; no "Or browse starter plans"; New routine opens the builder with `unit: sendTo.unit` and
    files what it saves in the folder `tr('For {0}', [name])` (at most 40 characters). After a send:
    `remember`, pop, snack "Sent {0} to {1}. It starts when they accept it."; a failure keeps the
    editor open with `messageFor(error)`.

- [ ] **Step 1: Failing tests**: profile `unit round-trips; a fake refuses anything else`;
  `AccountName mirrors a unit change to the profile while signed in`; controller `sendProgram returns
  the id; offline sets offline`; editor `send mode posts the days in order with weights and days a week`
  (`expect(api.sent.single.days.map((d) => d.name), ['Push A', 'Pull A', 'Legs'])`), `a lb client's
  builder shows lb`, `a day made here lands in "For Mona"`, `nothing is enrolled on the coach's phone`
  (`routines.activeProgram` unchanged), `offline Send keeps the editor with "You're offline. Connect and
  try again."`, `Save as template calls saveTemplate`, `reopening opens on the last days sent`,
  `Arabic at text scale 2.0: Send reachable`.
- [ ] **Step 2: Run** the four test files — FAIL.
- [ ] **Step 3: Implement**; own-program behaviour of the editor and builder stays as it is
  (existing `program_editor_screen_test.dart` and builder tests unchanged and green).
- [ ] **Step 4: Run** the four files, `flutter test test/screens/program_editor_screen_test.dart` and the builder's tests — PASS.
- [ ] **Step 5: Commit** `Program editor sends to a client, in their unit (coach-2 T10)`.

### Task 11: Plan: the current program, sending and templates

**Files:**
- Create: `lib/screens/coach/client_plan_tab.dart`, `lib/screens/coach/send_program_sheet.dart`
- Modify: `lib/screens/coach/client_screen.dart`, Arabic catalog
- Test: `test/screens/coach/client_plan_test.dart`

**Interfaces:**
- Consumes: `ClientStats.currentProgram`, `CoachPrograms.latestSent`, `CoachTemplates.of` (Task 5),
  `CoachController` (Task 10), `openProgramEditor(sendTo:)`, `CoachSendMemory`, `ClientSummary.profile?.unit`.
- Produces: **Plan** shows the running program (name, "From you" when `fromCoach`, else "{0}'s own",
  "Started {0}", each day "{name} · {n} exercises"), or "No program running."; then the latest send:
  "Sent {0} on {1}. Waiting for {2} to start it." / "Started on {0}." / nothing; then **Send a
  program** → `showSendProgramSheet(context, SendTarget)`: **New program** (the editor in send mode;
  labelled **Send a new version** when `lastSent` exists) and **From my templates** (the coach's
  templates: name, days; tap → a preview of the days → **Send to {0}**; ⋯ **Delete**; empty: "No
  templates yet. Save one from the program editor."). No **Import a PDF** (plan 4). `SendTarget.unit`
  is the client profile's unit, else the coach's.

- [ ] **Step 1: Failing tests**: `shows the running coach program with its days`; `a pending send shows
  "Waiting for Mona to start it."`, `then "Started on 5 Nov." after accept`; `New program opens the
  editor for Mona in her unit`; `a template sends from its preview`
  (`expect(api.sent.single.name, 'Push Pull Legs')`); `deleting a template removes it live`;
  `backupOff shows its line`; `no Import a PDF entry`.
- [ ] **Step 2: Run** `flutter test test/screens/coach/client_plan_test.dart` — FAIL.
- [ ] **Step 3: Implement**.
- [ ] **Step 4: Run** — PASS, plus `flutter test test/l10n`.
- [ ] **Step 5: Commit** `Client page: plan, send a program, templates (coach-2 T11)`.

### Task 12: The client previews and starts a program

**Files:**
- Create: `lib/screens/coach/coach_program_screen.dart`, `lib/widgets/coach_program_card.dart`
- Modify: `lib/state/client_coach_controller.dart` (`acceptProgram`; optional `syncNow` and
  `workoutInProgress` in the constructor, wired in `MyCoachScreen` and the new screen),
  `lib/app_routes.dart` (`coachProgram = '/coach/program'`, `{'id': String}`,
  `guarded({signedIn, backupOn, coach})`; plan 3's push opens it), `lib/screens/home_screen.dart`
  (the card after `HomeNudges`), `lib/screens/coach/my_coach_screen.dart` (the card under the coach),
  `test/support/harness.dart` (`pumpApp` takes `FakeSyncRemote? syncRemote`, so a `FakeCoachApi`'s
  accept lands where the app's sync engine pulls), Arabic catalog
- Test: `test/screens/coach/coach_program_screen_test.dart`, `test/state/client_coach_controller_test.dart`

**Interfaces:**
- Consumes: `List<PendingProgram>` provider (Task 5), `CoachApi.acceptProgram`, `AcceptedProgram` (Task 4),
  `SyncController.syncNow`, `HistoryStore.inProgress`, `RoutineStore`, `SharedExercise.describe`.
- Produces:
  - `ClientCoachController.acceptProgram(PendingProgram p) → Future<AcceptedProgram?>` — refuses
    while `workoutInProgress()`; folder `tr('From Coach {0}', [p.coachName])` cut to 40 characters;
    after the call, `syncNow()` within 15 s.
  - `class CoachProgramCard extends StatelessWidget` — the newest pending send: "{0} sent you {1}"
    with **Open**; on Home only while not hidden by **Not now** for that id
    (`coach.programSeen.<id>` in prefs).
  - `CoachProgramScreen(id)`: the program's name, "From Coach {0}", days a week, each day with its
    exercises (`describe(unit)` in the client's unit); **Start this program** (or **Use the new
    version** when `update`), **Not now**. A send no longer pending: "This program isn't available
    any more." After accept: pop to Home with "{0} is your plan. Up next: {1}." or, for an update,
    "Coach updated {0}." (one name) / "Coach updated {0} routines."; if the sync didn't finish:
    "It's on its way. It shows when your phone syncs."

- [ ] **Step 1: Failing tests**: `Home and Coach show "Karim sent you Push Pull Legs"`; `the preview lists
  each day's exercises in kg for a kg client`; `Start this program calls accept with folder "From Coach
  Karim", syncs, and the program is running locally with three days`; `an update says "Coach updated
  Push A."`; `a running workout turns the button off with "Finish your workout first. The new version
  starts with your next one."` (`expect(api.accepted, isEmpty)`); `Not now hides the Home card for that
  send but not Coach's`; `programReplaced shows its line`; `offline shows the offline line and writes
  nothing`; `Arabic at text scale 2.0 on 320×568: Start reachable`.
- [ ] **Step 2: Run** `flutter test test/screens/coach/coach_program_screen_test.dart test/state/client_coach_controller_test.dart` — FAIL.
- [ ] **Step 3: Implement**.
- [ ] **Step 4: Run** — PASS, plus `flutter test test/l10n`.
- [ ] **Step 5: Commit** `Client side: preview and start a coach's program (coach-2 T12)`.

### Task 13: Coach-written documents on the client's phone (sync convergence)

**Files:**
- Create: `test/cloud/sync/coach_documents_test.dart`

**Interfaces:**
- Consumes: `test/fixtures/coach_program.json` (Task 2), `Device`, `fakeRemote`, `TestClock`,
  `SqliteTestDb` from `test/cloud/sync/sync_harness.dart`, as `mcp_documents_test.dart` uses them.

- [ ] **Step 1: Write the tests** (they should pass with no app change; a failure is a bug in the
  server's documents, fixed in `programs.ts` and the fixture regenerated):
  - `the fixture's program lands whole: running, days in order, folder, items, the new exercise as the
    lifter's own` (`expect(report.malformed, 0)`; `routines.activeProgram!.id == programId`;
    `routinesIn(programId).map((r) => r.name) == ['Push A', 'Pull A', 'Legs']`).
  - `a new version while the client edits the old routine offline`: phone A edits `Push A` offline;
    the server tombstones it and adds the new days; A comes online and syncs: `Push A` (old id) is
    gone locally and stays a tombstone in the remote, the new `Push A` is there once, the run's
    `SyncReport.routinesDeletedElsewhere` names the old one (what Recently deleted keeps), and
    `report.rejected == 0`.
  - `a workout in progress from the old routine keeps every set`: phone B logs 3 sets offline on a
    session from the old `Push A`; the server tombstones it; B syncs: 3 set documents in the remote,
    the session's `routineId` is null, finishing it later works.
  - `a copy the client made of a coach routine is untouched by the new version`.
- [ ] **Step 2: Run** `flutter test test/cloud/sync/coach_documents_test.dart` — PASS (fix what fails).
- [ ] **Step 3: Commit** `Sync convergence for coach-written programs (coach-2 T13)`.

### Task 14: Two accounts: send, start, train, watch live

**Files:**
- Modify: `test/coach/two_accounts_flow_test.dart` (a second `testWidgets`; both phones get the one
  `FakeSyncRemote` through Task 12's `pumpApp(syncRemote:)`), `docs/plan/manual-steps.md`
  (a "Coach programs and progress (plan 2)" section)

**Interfaces:**
- Consumes: everything above with fakes: one `FakeSyncRemote`, `FakeCoachLinks`, `FakePublicProfiles`,
  `FakeCoachPrograms`, `FakeCoachTemplates`, `FakeClientData(remote, links:, coachUid:)` and
  `FakeCoachApi(remote:, programs:, templates:)`, as the first test's `_Server` holds them.

- [ ] **Step 1: Write the test** `coach sends a program, client starts it and trains, coach sees it live`:
  link the two accounts (as the first test, body on); coach: Clients → Mona → Plan → Send a program →
  New program, add three of the coach's routines, Send to Mona → "Sent …"; client: Home card "Karim sent
  you …" → Open → Start this program → "… is your plan." and the folder "From Coach Karim" holds the
  three days; start day 1, log a set, finish, sync; coach: Clients shows "1/3 workouts this week ·
  Last workout Today"; the client page's Workouts lists it with its set; while the page is open a
  second finished workout pushed for Mona (`remote` commit as her phone would) appears without
  reopening; Plan shows "Started on …"; Mona ends coaching → the coach's page goes to Clients with
  "You no longer coach this client.".
- [ ] **Step 2: Run** `flutter test test/coach/two_accounts_flow_test.dart` — PASS (fix what fails).
- [ ] **Step 3: Manual steps**: deploy
  `firebase deploy --only functions:coach,functions:deleteUserData -P workout-tracker-csen1114`
  (the new routes and template cleanup), then
  `firebase deploy --only firestore:rules,firestore:indexes -P workout-tracker-csen1114` and wait for
  the `coachPrograms` index to finish building (console › Firestore › Indexes); check
  `curl -i -X POST https://againgym.web.app/api/coach/templates` answers 401; then the two-phone try:
  send, start, train, the coach's page updating, a second version ("Coach updated …"), Not now, a
  workout in progress blocking the start, body off hiding Body, airplane mode on the coach's page.
- [ ] **Step 4: Run the whole suite**: `flutter analyze`, `flutter test`, `npm --prefix functions test`,
  `npm --prefix tool/firestore_rules_test run test:emulator` — all PASS.
- [ ] **Step 5: Commit** `Coach programs and progress: two-account flow and deploy steps (coach-2 T14)`.

**Owner STOP after this plan:** deploy the function, rules and index, then try the flow on two
phones before plan 3.

## Spec conflicts and gaps this plan settles

- §11 lets the coach read the client's head document but "never `consent`", which lives in the head:
  the plan doesn't open the head and follows `sessions`/`programs` instead (§5's "listeners on the
  head document" changes accordingly).
- §3 "with the client's unit": the unit was never in the cloud; the plan adds `profiles/{uid}.unit`.
- §3 "a session in progress keeps the routine it started from": sync's `setNull` clears that link on a
  phone that pulls the tombstone; the plan blocks accepting on the phone with the workout and keeps
  every set on any other phone.
- §3 says "the existing program editor" but that editor writes the coach's own local routines; the
  plan's send mode builds from them without enrolling anything on the coach's phone.
- §3 "Coach updated Push A" needs a match between versions; the plan matches day names.
- A replaced coach routine shows in the client's Recently deleted (it is a delete from another
  device); restoring it gives the client their own copy, which the next version leaves alone.
