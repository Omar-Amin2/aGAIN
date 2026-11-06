# Coach 5: Comments, form-check videos, nutrition targets, paid-until and flags Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The coach comments on a finished workout (or one exercise in it), a check-in or a form-check
video, and the client replies in that thread. The client records a form check of up to 60 s and sends
it, and the coach watches it and replies. Each video's cloud copy is deleted 30 days after the coach
first opened it, unless he pins it. The coach sets nutrition targets, which the client sees read-only
on Nutrition, and records a paid-until date that reminds both sides. The coach's Clients list puts the
clients who have fallen behind first, each with a flag that says why.

**Architecture:**
- **Comments** are a new synced table, `comments` (schema v10), in the client's data:
  - the coach writes his through the `coach` REST function (`deviceId: 'coach'`, `put`, `touchHead`);
  - the client writes replies on the phone, and the normal engine uploads them;
  - one trigger on `users/{client}/comments/{id}` pushes the other side, with claims and plan 3's 12 h window.
- **Nutrition targets** are the synced singleton `coachTargets/current` (same v10). Only the function
  writes it, and a trigger tells the client.
- **Form-check videos** go to Storage at `users/{client}/videos/{id}.mp4`:
  - the phone uploads the file first, then writes its record `users/{client}/videos/{id}` straight to
    Firestore. It does not go through the engine, because `seenAt`, `pinned`, `expiresAt`, `removedAt`
    and `countedBytes` are server fields;
  - the record trigger counts the object's real size into `coaches/{coach}.videoBytes`, which the
    Storage rules check, sets the expiry and pushes the coach;
  - a daily job deletes expired copies and orphan files.
- **Paid-until** sits on the link. An hourly scheduler sends the 5-day and the on-the-day reminders at
  09:00 local.
- **The flags** are worked out on the coach's phone from the link (`checkinOpenAt`, `paidUntil`) and
  each row's bounded `ClientWeekWatch` (P26). The watches move up from the rows to the screen so the
  list can sort.

**Tech Stack:**
- App: Flutter, Provider, sqflite (schema v10), Firebase Auth/Firestore/Storage, `video_player`
  (present), `image_picker` `pickVideo` (present), `video_compress` (new).
- Functions: Cloud Functions v1 Firestore triggers and v2 HTTPS and scheduler, in TypeScript, tested
  with `node --test`.
- Rules tests: `@firebase/rules-unit-testing`.

**Spec:** `docs/superpowers/specs/2026-11-03-coach-client-design.md`. This plan covers:
- §5: the Clients flags and the client page's Videos and Plan;
- §6: comments and form-check videos;
- Goals 5–9;
- §8: the rows for comments, videos, nutrition and paid-until;
- §9: the routes `/coach/thread` and `/coach/video`;
- §10: the video storage counter, at Pro Coach's 40 GB until step 10;
- §11, §12, §13;
- §14: steps 8–9;
- §15;
- "Changed in plan 3" and "Changed in plan 4".

Plans 1–4 are done and say what exists:
- `docs/superpowers/plans/2026-11-03-coach-1-foundation.md`
- `2026-11-04-coach-2-programs-progress.md`
- `2026-11-05-coach-3-notifications.md`
- `2026-11-06-coach-4-checkins-import.md`

Their rulings bind here:
- Rulings 1–11 (plan 1, `.superpowers/sdd/2026-11-03-coach-1-foundation/progress.md`);
- P1–P26 (plan 2, `.superpowers/sdd/2026-11-04-coach-2-programs-progress/rulings.md`);
- Q1–Q17 (plan 3, `.superpowers/sdd/2026-11-05-coach-3-notifications/rulings.md`);
- R1–R8 (plan 4, `.superpowers/sdd/2026-11-06-coach-4-checkins-import/rulings.md`).

This is plan 5 of 5:

| Plan | Spec steps (§14) |
|---|---|
| 1 Foundation (done) | 1 profile; 2 linking, rules, streams, guard; the switch |
| 2 Programs and live progress (done) | 3 send program; 4 coach home and client page |
| 3 Notifications (done) | 5 FCM, tap routing, invite app links |
| 4 Check-ins, photos, AI import (done) | 6 check-ins and shared photos; 7 PDF import |
| **5 Threads and coach tools** (this) | 8 comments and videos; 9 nutrition, paid-until, flags |

**Out of scope:** step 10, the Coach plan in RevenueCat. That means:
- no tiers and no promotional Pro;
- every coach keeps Pro Coach's limits: 40 GB of videos and 50 clients (§14);
- the counter and the rule that checks it are built here, and only the limit changes in step 10.

## Decisions (each marked "my call" where the spec leaves it open)

**Comments**
- **Flat thread fields** (my call, §11 says `target {kind, id, exerciseId?}`): `targetKind`
  (`workout` | `checkin` | `video`), `targetId`, `exerciseId?`. The rules check them and the coach's
  query filters on them, and both need top-level fields. Each comment also carries:
  - `linkId`, because the coach reads only his own link's comments, as P19 and R5 set;
  - `authorUid`, `text` (1–2000 characters) and `createdAt` (int ms).
- **One thread per workout** (my call, §6 "a workout, an exercise in it"): a comment on one exercise
  is in the workout's thread, tagged with `exerciseId` and shown as "On {exercise}".
- **Comments are created once and never edited** (my call, YAGNI). Each side writes its own.
- **The rules check a comment's shape, not who wrote it** (my call). A phone re-uploads every local row
  when Back up & sync comes back on, and the coach's comments are among them. A rule on `authorUid`
  would block that sync for good.
- **What pushes:**
  - the trigger trusts only server facts: `deviceId == 'coach'` together with the link's coach as
    author pushes the client `commentAdded`; the client as author on any other device pushes the coach
    `commentReply`;
  - plan 3's 12 h window, counted from `createdAt`, keeps a re-upload from pushing again;
  - 30 comment pushes a link a day, both directions together.
- **The thread's key in a push** (my call, §8 "ids only"): `targetId = '{kind}:{id}'`. The payload
  stays `{type, linkId, targetId}`.
- **The coach writes at most 100 comments a link a UTC day** (429 `tooManyComments`).
- **The client can reply on a phone without a network**: the reply is a synced row like any other.
- **On a phone that doesn't back up**, sending is refused with plan 4's `otherPhoneBacksUp` line,
  because the reply would never upload (I2).

**Form-check videos**
- **The record is written once by the client, straight to Firestore, and is not in SQLite** (my call,
  §11 lists `videos` as synced). Only functions change it afterwards.
  - The engine has no field that is pulled but never pushed, so a synced copy would let a phone
    overwrite `pinned` and `expiresAt` and dodge retention.
  - Both sides read it live, as `checkinRequests` are read (plan 4). Videos need a connection anyway.
  - The client keeps the compressed file at `documents/form_checks/{id}.mp4` ("photos and videos stay
    the client's", §2).
- **Order** (my call): upload the file, with Storage `customMetadata.linkId`, then create the record
  (`sentAt` = server time).
  - A file left without a record is an orphan. The daily job deletes any such file over 24 h old under
    an active link's client.
  - The record trigger checks that the file exists. A missing file gets `removedAt` at once.
- **Retention** (my call where §6 is silent):

  | Case | When the cloud copy is deleted |
  |---|---|
  | Opened by the coach | 30 days after his first open (`openVideo` sets `seenAt` once) |
  | Pinned | Never while pinned; at most 10 pinned a link (409 `tooManyPinned`) |
  | Unpinned | `max(seenAt + 30 d, now + 7 d)` |
  | Never opened | 60 days after `sentAt` (otherwise storage would grow without limit) |
  | Link ended | Next daily run (`expiresAt = now`, pins dropped), as photos are unshared (R3) |

  - Deletion: the daily job `coachVideoRetention` (03:00 UTC) deletes the file and writes `removedAt`.
  - It finds them with a collection-group query `videos where expiresAt <= now`. `Store` gains
    `queryGroup`.
- **The storage counter is top-level `coaches/{uid}.videoBytes`** (my call, §11 puts it under
  `usage`).
  - `importPlan` rewrites `usage` whole every month, which would reset it. Storage isn't monthly.
  - The record trigger counts the object's real size (`countedBytes` on the record, once). Removal
    takes it off; so does a hard delete (the trigger's `onWrite` with no after).
  - The Storage rule refuses an upload that would take the coach over `videoQuotaBytes = 40 GiB`.
- **Length and size** (my call, §6 "60 s … rejected above 25 MB"):
  - the phone enforces 60 s: the camera's `maxDuration`, and a picked video's length is measured;
  - the record's `durationMs` must be ≤ 61 000 in the rules;
  - Storage rules enforce < 25 MiB and `video/mp4`;
  - the server never decodes a video.
- **Entry points** (my call, §6 "from a set in a workout (live or finished)"):
  - a live workout: the exercise ⋮ menu's **Record form check**, which tags the card's most recent
    logged set. The set-type sheet is off for Beginners, so it can't be the way in;
  - a finished workout: the workout sheet's (`showSessionDetail`) exercise header;
  - both offer **Record** or **Choose a video**.
- **The coach watches a downloaded copy** (my call):
  - `writeToFile` into `temp/coach_videos/`, deleted when the screen closes and at launch;
  - never a download URL, which would outlive the link (P12: nothing kept beyond memory, except this
    file while it plays).

**Nutrition targets**
- The singleton `coachTargets/current` holds:
  - `{linkId, coachUid, coachName, kcal, protein, carbs, fat, note, setAt}`;
  - kcal is 800–6000; protein 0–500, carbs 0–1000 and fat 0–400 are grams; all are integers;
  - the note is at most 280 characters.
- **Clear** writes nulls with a new `setAt`. It is never a tombstone, since tombstones are final.
- The client shows them only while that link is active and `setAt >= link.createdAt`.

**Paid-until**
- **Paid-until is a date** (my call): `paidUntil: 'YYYY-MM-DD'`, `paidNote` of at most 60 characters,
  and the server-only `paidRemindAt` (ms) and `paidRemindStage` (`'soon' | 'today'`).
  - A date may be from 365 days back to 730 days ahead.
  - `{until: null}` clears all four.
  - A re-made link starts without them: `acceptInvite` writes a new link whole.
- **When reminders go** (my call): at 09:00 in the client's `profiles.tz`, else the coach's, else UTC.
  - Stage `soon` is 5 days before, if that is still ahead when the date is set; stage `today` is the date.
  - The hourly `coachPaidSchedule` sends them, with the 12 h staleness skip.
  - One claim per link, date and stage.
  - The client gets `paidSoon` or `paidToday`; the coach gets `clientPaidSoon` or `clientPaidToday`.
    It is a pair per side, as plan 3's `linkEnded…` pair.

**Flags** (§5, my call where it is loose)
- `quiet`:
  - the newest finished workout is more than 7 days old;
  - or there is none and the link is more than 7 days old, so a new client isn't flagged.
- `behind`:
  - the running program plans `planned` days a week, and `done * 2 < planned`;
  - it shows only when today is Friday or a later day of the coach's current week, by the week start
    in his Settings ("by Friday", read literally).
- `checkinLate`: `checkinOpen` is set and `now - checkinOpenAt > 3 days`.
- `paidSoon`: `paidUntil` is 0–5 days from today. `paidPast`: `paidUntil` is before today.
- **Sorting:** flagged clients come first, most flags first, then by name. The rest come by name.

**Pushes** (new `PushKind`s, each claimed, data exactly `{type, linkId, targetId}`)
- `commentAdded`, `commentReply`, `videoSent`, `targetsChanged`, `paidSoon`, `paidToday`,
  `clientPaidSoon`, `clientPaidToday`.
- No switch for any of them. §8 has none.

## Global Constraints

**Carried over**
- Everything in plans 1–4's Global Constraints still holds:
  - `tr()`, with Arabic in the same task, added by hand to `lib/l10n/ar_catalog.dart` **and**
    `tool/l10n/ar/extra.json`. **Never run `tool/l10n/build_catalog.py`**;
  - `PositionedDirectional` / `EdgeInsetsDirectional`;
  - no whole-file `dart format`;
  - offline calls fail within 15 s with a line;
  - in-app paths say "Settings › Account › Coach" and "Clients" (Ruling 8).

**The gate and the app**
- Everything sits behind the coach gate: Remote Config `coach_enabled` **and** `coach_access/{uid}`
  (`CoachGate.enabled`, Ruling 7).
  - Nothing coach-related runs or shows without it.
  - Routes wait on `CoachGate.settled` (Q3, Q12–Q15).
  - The functions' coach-only routes call `requireCoach`.
- Offline-first: SQLite is the source of truth and Firestore mirrors it.
  - The synced collections `comments` and `coachTargets` bump the schema from **v9 to v10**:
    `Schema.newTables(10)`, `SyncTriggers.drop(9)`, `SyncTriggers.create(10)`.
  - `syncedCollection()` in firestore.rules, `CloudDataEraser.collections` and
    `FakeSyncRemote.syncedCollections` stay equal (an existing test checks).
- Providers are wired by hand in `appProviders()` (`lib/main.dart`). Test fakes are wired through
  `pumpApp` (`test/support/harness.dart`).

**Functions**
- Region `europe-west1`. The `coach` REST function writes as `deviceId: 'coach'` (`coachDevice`), with
  `put` / `stamped()` and a head `touchHead`.
- No verbatim copies of a logic block:
  - from `server.ts`: `requireCoach`, `parseBody`, `json`, `fail`, `decodeId`, now exported;
  - from `programs.ts`: `requireActiveLink`;
  - from `checkins.ts`: `requireLinkInTxn`, now exported;
  - from `triggers.ts`: `claim`, `claimCapped`, `nameOf`, `activeLink`, `okId` and `eventWindowMs`,
    now exported. New handlers live in their feature's file;
  - `store.ts`'s `millis`;
  - `nextDue` and `validZone` from `checkins.ts`.
- Pushes:
  - every trigger push is claimed (`coach_pushes`, `expireAt` 30 days) before sending;
  - the copy lives in `push.ts`, per language, with U+2068/U+2069 isolates in Arabic;
  - never a comment's text, a note, a weight, a target value, an exercise name or a video in a
    payload or a notification.
- Every new push kind has:
  - its row in `pushRoute` (`lib/services/push/push_route.dart`);
  - its English mirror in `FakePushServer` (`test/support/fake_push_server.dart`), as plans 3 and 4 do.

**Rules**
- Every new rule gets a rules-emulator test in `tool/firestore_rules_test` (`rules.test.mjs`,
  `storage.test.mjs`).
- Every new `allow` starts with `isOwner(`, or keeps the coach branch inside the existing
  `coachOf(userId) && …` form (`test/cloud/firebase_config_test.dart`).
- No `users/` write condition holds a top-level `||`. Alternatives go in a helper function, as
  `validPhotoFields` does.
- A coach reads a comment, video or target only when its `linkId` is his active link **and** it is of
  that link's generation:
  - comments by `createdAt` (ms);
  - targets by `setAt` (ms);
  - videos by `sentAt` (timestamp);
  - all against `link.createdAt`.

**Tests**
- Use `package:clock` with `withClock`/`fakeAsync` in Dart, and `deps.now()` in functions; never the
  wall clock.
- A test that ends with a failed gate check disposes the gate in the test body.
- Each new or changed screen has an Arabic test at text scale 2.0 on a 320×568 surface. It checks that
  the screen's main action is reachable, and fails on any overflow.

**Limits (exact)**

| What | Limit |
|---|---|
| Comment | 1–2000 characters |
| Coach comments | 100 a link a UTC day |
| Comment pushes | 30 a link a day |
| Video | 60 s; 720p on the phone; < 25 MiB (26 214 400 bytes); `video/mp4` |
| Video note | ≤ 500 characters |
| Video pushes | 10 a link a day |
| Pinned videos | 10 a link |
| Video retention | 30 days after first open; 60 days unopened; unpin keeps ≥ 7 days; link end → next run |
| Orphan file | deleted after 24 h |
| Video storage | 40 GiB a coach |
| Targets | kcal 800–6000; protein ≤ 500, carbs ≤ 1000, fat ≤ 400 g; note ≤ 280 |
| Paid-until | date −365…+730 days; note ≤ 60; reminders 5 days before and on the day at 09:00 local |
| Flags | 7 days, half by Friday, 3 days, 5 days |

| Job | Schedule |
|---|---|
| `coachPaidSchedule` | every 60 minutes |
| `coachVideoRetention` | every day 03:00 UTC |

**Packages and process**
- New package: `video_compress` only, exact version, recorded in `docs/plan/decisions.md`. The entry
  is a `## ` heading with plan, date and source, then the bold decision, then why.
- If it doesn't resolve on the project's Flutter (3.47.6), use `light_compressor` behind the same
  `VideoCompressor`, and record that instead.
- After each task, run `flutter analyze` and the task's tests. At the end, run the whole suite (Task 13).
- No pushes, deploys or merges. Owner steps go to `docs/plan/manual-steps.md` (Task 13).
- Commits end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. **A link that ends, or ends and is made again, while threads, videos, targets and a paid-until
   exist.**
   - The coach reads none of the earlier generation's comments, videos or targets.
   - The videos' cloud copies go at the next daily run, and their bytes leave the counter.
   - The client's threads stay, read-only.
   - Nutrition stops showing that coach's targets.
   - Paid reminders stop.
   - A re-made link carries no `paidUntil`.
   - Tests in Tasks 1, 2, 3, 4, 7, 10 and 11.
2. **A video that is too long, too big, sent offline, interrupted mid-upload, or sent from a phone that
   doesn't back up.**
   - One line, and no record.
   - A file left by an interrupted send is swept after 24 h.
   - The counter counts a video once, even when the trigger runs twice.
   - A client delete takes its bytes off.
   - Tests in Tasks 2, 4 and 8.
3. **The retention clock.**
   - It runs from the coach's *first* open, not his latest.
   - A video never opened goes at 60 days.
   - The eleventh pin is refused.
   - An unpin keeps the video at least 7 days.
   - A run that meets an already-deleted file still writes `removedAt`, and a second run changes nothing.
   - Tests in Tasks 2 and 9.
4. **Dates and weeks.**
   - A paid-until in a zone other than UTC, across a DST change, set fewer than 5 days ahead, or set
     for today.
   - The `behind` flag with a Saturday, Sunday or Monday week start, on Thursday and on Friday.
   - `quiet` for a client linked 3 days ago who hasn't trained.
   - Tests in Tasks 3 and 12.
5. **Duplicate or late comment pushes.**
   - A phone re-uploading its comments after Back up & sync comes back on pushes nothing (12 h window
     and claims).
   - A reply written offline pushes once when it syncs within 12 h.
   - The thirty-first push of the day is dropped.
   - A forged `deviceId: 'coach'` comment by the client never reaches the coach as a reply.
   - Tests in Tasks 1 and 7.

---

### Task 1: Comments on the server

**Files:**
- Create: `functions/src/coach/comments.ts`, `functions/test/coach_comments.test.ts`
- Modify:
  - `functions/src/coach/push.ts` (kinds, copy, `CopyArgs.thing`);
  - `functions/src/coach/triggers.ts` (exports only);
  - `functions/src/coach/checkins.ts` (export `requireLinkInTxn`);
  - `functions/src/coach/server.ts` (route; `decodeId` exported);
  - `functions/src/index.ts`, `firestore.indexes.json`, `functions/test/coach_push.test.ts`.

**Interfaces:**
- Consumes:
  - `requireActiveLink(store, coachUid, clientUid)` → `{linkId, link, account, coachName}`;
  - `put`, `touchHead`, `Account`, `coachDevice`, `millis`, `serverTime`, `CoachError`.
- Produces:
  - `triggers.ts` exports, unchanged in behaviour:
    - `claim(deps, key, linkId)`;
    - `claimCapped(deps, key, linkId, dayField, cap)`;
    - `nameOf(deps, uid)`;
    - `activeLink(deps, linkId, clientUid)`;
    - `okId(v)`, `eventWindowMs`, `futureSlackMs`;
    - `activeLinkOfClient(deps, clientUid)`.
  - `checkins.ts` exports `requireLinkInTxn(t, linkId, coachUid, clientUid)`.
  - `export type CommentKind = 'workout' | 'checkin' | 'video'; export const commentKinds: CommentKind[];`
  - `export const maxCommentChars = 2000; export const maxCoachCommentsPerDay = 100; export const maxCommentPushesPerDay = 30;`
  - `addComment(store, coachUid, clientUid, body, now): Promise<{ id: string }>`. Its full signature:
    `export async function addComment(store: Store, coachUid: string, clientUid: string, body: Record<string, unknown>, now: number): Promise<{ id: string }>`
    - `requireActiveLink` first.
    - Body: `{kind: CommentKind, targetId: string (okId, ≤ 128), exerciseId?: string | null (≤ 128), text: string}`.
    - `text` is trimmed and must be 1–2000 characters, else 400 `badRequest`.
    - The target must be of this link and generation, else 404 `targetGone`:
      - `workout`: `users/{client}/sessions/{targetId}` live (not `deleted`, no `deletedAt`) and finished;
      - `checkin`: `checkins/{targetId}` with `linkId` this link and `submittedAt >= millis(link.createdAt)`;
      - `video`: `videos/{targetId}` with `linkId` this link and `millis(sentAt) >= millis(link.createdAt)`.
    - 429 `tooManyComments`: the link's comments `orderBy createdAt desc` limit 100, of which 100 are
      this coach's since the UTC day's start. The check is outside the transaction, as R2.
    - Then one transaction:
      - `requireLinkInTxn`;
      - `put(t, users/{client}/comments/{uuid}, {linkId, targetKind, targetId, exerciseId (null when none), authorUid: coachUid, text, createdAt: now}, null, now, coachDevice)`;
      - `touchHead(t, account, coachDevice)`.
  - Route `POST /api/coach/clients/{clientUid}/comments` → 201 `{id}`, coach-only.
  - `PushKind` gains `'commentAdded' | 'commentReply'`. `CopyArgs` gains `thing?: CommentKind`.
  - Copy (exact). `{thing}` is filled as follows:

    | Kind | en | ar |
    |---|---|---|
    | commentAdded | your workout / your check-in / your form check | تمرينك / متابعتك / فيديو أدائك |
    | commentReply | their workout / their check-in / their form check | تمرينه / متابعته / فيديو أدائه |

| Kind | en title | en body | ar title | ar body |
|---|---|---|---|---|
| commentAdded | {coach} commented on {thing} | Tap to read it and reply. | علّق {coach} على {thing} | اضغط لتقرأه وترد. |
| commentReply | {client} replied on {thing} | Tap to read it. | ردّ {client} على {thing} | اضغط لتقرأه. |

  - `onCommentCreated(deps, clientUid, id, doc)`. Its full signature:
    `export async function onCommentCreated(deps: PushDeps, clientUid: string, id: string, doc: Data): Promise<void>`
    - It acts only when all of these hold:
      - `doc` is not `deleted` and `okId(id)`;
      - `linkId` is the client's active link (`activeLink`);
      - `targetKind` is in `commentKinds` and `okId(targetId)`;
      - `createdAt` is an int with `now - createdAt <= eventWindowMs` and
        `createdAt - now <= futureSlackMs`.
    - Coach to client: `deviceId === 'coach'` and `authorUid === link.coachUid` → `commentAdded` to
      the client, with `coach` = the coach's profile name.
    - Client to coach: `authorUid === clientUid` and `deviceId !== 'coach'` → `commentReply` to the
      coach, with `client` = `nameOf`.
    - Anything else pushes nothing.
    - It is claimed with `claimCapped(deps, 'comment|{client}|{id}', linkId, 'commentDay', 30)`.
    - Data: `{linkId, targetId: '{targetKind}:{targetId}'}`. Group: `thread|{targetKind}:{targetId}`.
  - `index.ts`: `coachCommentPush` (`users/{uid}/comments/{id}` `onCreate`).
  - `firestore.indexes.json` gains two indexes on `comments`:
    - `linkId` asc, `targetId` asc, `createdAt` asc (the thread);
    - `linkId` asc, `createdAt` desc (the daily count).

- [ ] **Step 1: Failing tests** (MemoryStore; link `c1_u1` active; profiles `c1 {name:'Karim'}`,
  `u1 {name:'Mona'}`; a finished session `s1`; `FakeMessenger` tokens on both sides):
  - **Writing a comment:**
    - `a coach comment on a workout is stored stamped as coach and moves the head`
      (`doc.deviceId === 'coach'`, `doc.authorUid === 'c1'`, `doc.targetKind === 'workout'`,
      `head.lastWriteDevice === 'coach'`);
    - `an exercise comment keeps exerciseId`;
    - `text '  '` → 400; 2001 characters → 400;
    - `a deleted session → 404 targetGone`; `an unfinished session → 404 targetGone`;
    - `a check-in of another link → 404 targetGone`;
    - `a check-in from before the link was re-made → 404 targetGone`;
    - `the 101st comment of the day → 429 tooManyComments`;
    - `ended link → 403 notLinked`; `client backup off → 409 backupOff`;
    - `no coach_access → 403 notAllowed`.
  - **The trigger:**
    - `a coach comment pushes Mona "Coach Karim commented on your workout" with targetId 'workout:s1'`;
    - `Mona's reply pushes Karim "Mona replied on their workout"`;
    - `the same comment twice → one push`;
    - `a comment created 13 h ago (a re-upload) → nothing`;
    - `a reply written offline 11 h ago that syncs now pushes once`;
    - `a comment by Mona written with deviceId 'coach' → nothing`;
    - `a comment authored by a stranger uid → nothing`;
    - `a comment on an ended link → nothing`;
    - `the 31st comment push of the day → nothing`;
    - `ten workout pushes and ten photo pushes don't count against comment pushes`.
  - **Copy:**
    - `Arabic commentAdded on a video reads "علّق المدرّب ⁨Karim⁩ على فيديو أدائك"`;
    - the every-kind loop covers 13 kinds.
- [ ] **Step 2: Run** `npm --prefix functions test`. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `npm --prefix functions test` and `npm --prefix functions run build`. Expected: PASS.
- [ ] **Step 5: Commit** `Coach comments: the addComment route and the thread push (coach-5 T1)`.

### Task 2: Form-check videos on the server

**Files:**
- Create: `functions/src/coach/videos.ts`, `functions/test/coach_videos.test.ts`
- Modify:
  - `functions/src/mcp/store.ts` (`queryGroup`, `MemoryStore`);
  - `functions/src/mcp/firestore_store.ts`;
  - `functions/src/coach/push.ts` (`videoSent`);
  - `functions/src/coach/server.ts` (routes);
  - `functions/src/coach/links.ts` (`cleanUpCoachData` unchanged: `coaches/{uid}` already goes);
  - `functions/src/index.ts`, `firestore.indexes.json`, `functions/test/coach_push.test.ts`.

**Interfaces:**
- Consumes: Task 1's exports, `requireActiveLink`, `pushTag`, `notify`.
- Produces:
  - `Store.queryGroup(collectionId: string, q?: Query): Promise<[path: string, Data][]>`
    - Not on `Txn`.
    - `MemoryStore` matches paths whose second-to-last segment is `collectionId`.
    - `FirestoreStore` uses `collectionGroup`.
  - Constants:
    - `export const maxVideoBytes = 25 * 1024 * 1024; export const videoQuotaBytes = 40 * 1024 ** 3;`
    - `export const maxPins = 10; export const keepAfterOpenMs = 30 * 86_400_000; export const keepUnopenedMs = 60 * 86_400_000;`
    - `export const unpinGraceMs = 7 * 86_400_000; export const orphanAfterMs = 86_400_000; export const maxVideoPushesPerDay = 10;`
  - `export interface VideoDeps extends PushDeps { deleteFile(path: string): Promise<void>; fileSize(path: string): Promise<number | null>; listFiles(prefix: string): Promise<{ path: string; createdAt: number }[]>; }`
  - `export const videoFile = (clientUid: string, id: string) => \`users/${clientUid}/videos/${id}.mp4\`;`
  - `export async function onVideoWritten(deps: VideoDeps, clientUid: string, id: string, before: Data | null, after: Data | null): Promise<void>`
    - **Create** (`before === null`), with `linkId` the client's active link:
      - `fileSize(videoFile)` null → set `{removedAt: now, expiresAt: null}` and stop;
      - otherwise, in one transaction, only when `countedBytes` is absent:
        `countedBytes = size`, `expiresAt = millis(sentAt) + keepUnopenedMs`, and
        `coaches/{coach}.videoBytes += size` (merge field `videoBytes`; a missing doc starts at 0);
      - then, when `now - millis(sentAt) <= eventWindowMs`:
        `claimCapped('video|{client}|{id}', linkId, 'videoDay', 10)` → `videoSent` to the coach,
        data `{linkId, targetId: id}`, group `video|{id}`.
    - **Hard delete** (`after === null`) with `before.countedBytes > 0` and no `before.removedAt` →
      `uncount` (below), and `deleteFile` (a 404 is fine).
    - Any other update → nothing.
  - `async function uncount(t: Txn, coachUid: string, bytes: number)`: in the caller's transaction,
    `videoBytes = max(0, videoBytes - bytes)`; nothing when `coaches/{coach}` is gone.
  - `export async function openVideo(store: Store, coachUid: string, clientUid: string, id: string, now: number): Promise<{ seenAt: number; expiresAt: number | null }>`
    - `requireActiveLink`.
    - 404 `videoGone` unless the record is this link's and generation's and has no `removedAt`.
    - The first call sets `seenAt = now` and, unless `pinned`, `expiresAt = now + keepAfterOpenMs`.
    - Later calls change nothing and answer the stored values.
  - `export async function pinVideo(store: Store, coachUid: string, clientUid: string, id: string, pinned: boolean, now: number): Promise<{ pinned: boolean; expiresAt: number | null }>`
    - Same checks as `openVideo`.
    - Pin: 409 `tooManyPinned` when 10 of the link's live videos are pinned; sets `{pinned: true, expiresAt: null}`.
    - Unpin: `expiresAt = max((seenAt ?? millis(sentAt)) + keepAfterOpenMs, now + unpinGraceMs)`.
  - Routes, coach-only:
    - `POST /api/coach/clients/{clientUid}/videos/{id}/open` → 200;
    - `POST /api/coach/clients/{clientUid}/videos/{id}/pin`, body `{pinned: boolean}` → 200.
  - `export async function expireLinkVideos(store: Store, linkId: string, clientUid: string, now: number): Promise<number>`
    - Every live record of the link (no `removedAt`) → `{pinned: false, expiresAt: now}`. Idempotent.
  - `export async function runVideoRetention(deps: VideoDeps, now: number): Promise<{ removed: number; orphans: number }>`
    - First, `queryGroup('videos', {where: [['expiresAt', '<=', now]], limit: 500})`. For each record:
      - `deleteFile` (a 404 is fine);
      - then, in one transaction, only if it is still due and has no `removedAt`:
        `{removedAt: now, expiresAt: null, countedBytes: 0}` and `uncount`.
    - Then, for each `coachLinks where status == 'active'`, `listFiles('users/{client}/videos/')`.
      A file older than `orphanAfterMs` with no record is deleted.
  - `index.ts`:
    - `coachVideoPush` (`users/{uid}/videos/{id}` `onWrite`, `failurePolicy: true`: the counter's
      transaction is idempotent);
    - `coachLinkPush` also runs `expireLinkVideos` on active → ended, before the push;
    - `coachVideoRetention = onSchedule({ schedule: 'every day 03:00', region: 'europe-west1', timeZone: 'UTC' }, …)`;
    - a `videoDeps()` built on `pushDeps()` plus Storage:
      - `file(path).getMetadata()` gives the size; a 404 is null;
      - `bucket.getFiles({prefix})` gives `timeCreated`.
  - `firestore.indexes.json`:
    - `videos` (`linkId` asc, `sentAt` desc);
    - a `fieldOverrides` entry `videos.expiresAt` with a `COLLECTION_GROUP` ascending index.
  - Copy:

| Kind | en title | en body | ar title | ar body |
|---|---|---|---|---|
| videoSent | {client} sent a form check | Tap to watch it and reply. | أرسل {client} فيديو أداء | اضغط لتشاهده وترد. |

- [ ] **Step 1: Failing tests** (MemoryStore; a fake `VideoDeps` with a file map; link `c1_u1`
  active, created at T0; video `v1` record `{linkId:'c1_u1', exerciseId:'seed-bench', bytes:6e6, durationMs:42000, sentAt:{millis:T0+1h}}`):
  - **The record trigger:**
    - `a new video counts its real size once and expires 60 days after sending`
      (file 6 000 123 bytes → `countedBytes === 6000123`, `coaches/c1.videoBytes === 6000123`,
      `expiresAt === T0+1h+60d`; run twice → still 6 000 123);
    - `it pushes Karim "Mona sent a form check" once`;
    - `a record without its file is marked removed and counts nothing`;
    - `the 11th video of the day pushes nothing but is counted`;
    - `a record on an ended link counts nothing and pushes nothing`;
    - `a hard delete takes its bytes off and deletes the file`;
    - `a hard delete after the coach's account is gone writes no coaches doc`.
  - **Open and pin:**
    - `open sets seenAt and expiresAt 30 days on; a second open a week later changes nothing`;
    - `pin clears expiresAt`; `the 11th pin → 409 tooManyPinned`;
    - `unpin 28 days after opening keeps it 7 more days`;
    - `unpin 2 days after opening keeps it to day 30`;
    - `open a removed video → 404 videoGone`;
    - `a video from the link's previous generation → 404 videoGone`;
    - `ended link → 403 notLinked`.
  - **Retention:**
    - `retention removes an expired video: file deleted, removedAt set, bytes off`;
    - `a second run changes nothing`;
    - `a file already gone still gets removedAt`;
    - `a pinned video stays`;
    - `an orphan file 25 h old is deleted; one 2 h old stays; a file with a record stays`.
  - **Link end:**
    - `ending the link expires its videos now and unpins them`
      (via `expireLinkVideos`; the next `runVideoRetention` removes them);
    - `coachVideoPush is built with failurePolicy and coachLinkPush calls expireLinkVideos`
      (a source check of `index.ts`).
  - **Store:** `MemoryStore.queryGroup finds videos under two clients and nothing under coaches`.
- [ ] **Step 2: Run** `npm --prefix functions test`. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `npm --prefix functions test` and `npm --prefix functions run build`. Expected: PASS.
- [ ] **Step 5: Commit** `Form-check videos on the server: counted, pushed, opened, pinned, retained (coach-5 T2)`.

### Task 3: Nutrition targets and paid-until on the server

**Files:**
- Create: `functions/src/coach/targets.ts`, `functions/src/coach/paid.ts`, `functions/test/coach_targets_paid.test.ts`
- Modify: `functions/src/coach/push.ts`, `functions/src/coach/server.ts`, `functions/src/index.ts`,
  `functions/test/coach_push.test.ts`

**Interfaces:**
- Consumes:
  - `requireActiveLink`, `requireLinkInTxn`, `put`, `touchHead`, `coachDevice`;
  - `checkins.ts`'s wall-clock helpers `localAsUtc`, `instantsOf` and `afterGap`, exported in this task;
  - `validZone`, and Task 1's `claim`, `nameOf` and `eventWindowMs`;
  - `notify`.
- Produces:
  - **Nutrition targets** (`targets.ts`):
    - `export interface Targets { kcal: number; protein: number; carbs: number; fat: number; note: string | null }`
    - `export async function setNutritionTargets(store: Store, coachUid: string, clientUid: string, body: Record<string, unknown>, now: number): Promise<{ setAt: number }>`
      - Body is `{kcal, protein, carbs, fat, note?}` (integers in the Global Constraints' ranges,
        note ≤ 280) or `{clear: true}`. Anything else → 400 `badRequest`.
      - One transaction, after `requireActiveLink`:
        - `requireLinkInTxn`;
        - `put(users/{client}/coachTargets/current, {linkId, coachUid, coachName, kcal, protein, carbs, fat, note, setAt: now}, previous, now, coachDevice)`.
          A clear writes the five values as null;
        - `touchHead`.
    - Route `POST /api/coach/clients/{clientUid}/targets` → 200 `{setAt}`, coach-only.
    - `export async function onTargetsWritten(deps: PushDeps, clientUid: string, after: Data | null): Promise<void>`
      - Acts only when `after.deviceId === 'coach'`, `kcal` is a number, the link is active and its
        coach is `coachUid`, and `now - setAt <= eventWindowMs`.
      - Claim `targets|{client}|{setAt}` → `targetsChanged` to the client, data `{linkId}`, group `targets`.
      - A clear pushes nothing.
    - `index.ts`: `coachTargetsPush` (`users/{uid}/coachTargets/{id}` `onWrite`, only when the id is `current`).
  - **Paid-until** (`paid.ts`):
    - `export const paidRemindHour = 9; export const paidSoonDays = 5;`
    - `export function localNine(date: string, tz: string): number`: 09:00 on that local date.
      It uses the same `Intl` wall-clock helpers as `nextDue`. Export `localAsUtc` and `instantsOf` /
      `afterGap` from `checkins.ts` rather than copying them. A skipped 09:00 lands after the gap.
    - `export function firstReminder(until: string, tz: string, now: number): { at: number; stage: 'soon' | 'today' } | null`
      - Stage `soon` is `localNine(until − 5 days)` when it is after `now`.
      - Otherwise stage `today` is `localNine(until)` when it is after `now`.
      - Otherwise null.
    - `export async function setPaidUntil(store: Store, coachUid: string, clientUid: string, body: Record<string, unknown>, now: number): Promise<{ paidUntil: string | null; paidNote: string | null }>`
      - Body `{until: 'YYYY-MM-DD' | null, note?: string}`. `until` must be a real calendar date within
        −365…+730 days of the UTC today, and `note` ≤ 60 characters, else 400 `badRequest`.
      - The zone is `profiles/{client}.tz` if `validZone`, else `profiles/{coach}.tz`, else `'UTC'`.
      - It writes the link fields `paidUntil`, `paidNote` and `paidRemindAt`/`paidRemindStage` from
        `firstReminder`. With `until: null` it clears all four.
    - Route `POST /api/coach/clients/{clientUid}/paid` → 200, coach-only.
    - `export async function runPaidSchedule(deps: PushDeps, now: number): Promise<{ reminded: number; skipped: number }>`
      - It reads `coachLinks where paidRemindAt <= now`.
      - A link that isn't active → clear `paidRemindAt` and `paidRemindStage`.
      - Due more than `eventWindowMs` ago → `skipped`.
      - Otherwise claim `paid|{linkId}|{paidUntil}|{stage}` and push both sides:
        - stage `soon` → `paidSoon` to the client and `clientPaidSoon` to the coach;
        - stage `today` → `paidToday` and `clientPaidToday`;
        - data `{linkId}`, group `paid`.
      - Then, in a transaction, only if `paidRemindAt` is unchanged: after `soon`, set stage `today` at
        `localNine(paidUntil)` in the zone as it is now; after `today`, clear both.
    - `CopyArgs` gains `date?: string` (`YYYY-MM-DD`). The copy formats it in UTC: en
      `Intl.DateTimeFormat('en-US', {month:'short', day:'numeric'})` ("Dec 1"), ar
      `Intl.DateTimeFormat('ar-u-nu-latn', {month:'long', day:'numeric'})` ("1 ديسمبر").
    - `index.ts`: `coachPaidSchedule = onSchedule({ schedule: 'every 60 minutes', region: 'europe-west1', timeZone: 'UTC' }, …)`.
  - Copy (exact):

| Kind | en title | en body | ar title | ar body |
|---|---|---|---|---|
| targetsChanged | {coach} set your nutrition targets | Open Nutrition to see them. | حدّد {coach} أهداف تغذيتك | افتح أهداف التغذية لتراها. |
| paidSoon | Coaching with {coach} is paid until {date} | That's in 5 days. | تدريبك مع {coach} مدفوع حتى {date} | يتبقى 5 أيام. |
| paidToday | Coaching with {coach} is paid until today | Talk to your coach about what's next. | تدريبك مع {coach} مدفوع حتى اليوم | تحدّث مع مدرّبك عن الفترة التالية. |
| clientPaidSoon | {client}'s coaching is paid until {date} | That's in 5 days. | تدريب {client} مدفوع حتى {date} | يتبقى 5 أيام. |
| clientPaidToday | {client}'s coaching is paid until today | Record their next payment in their Plan. | تدريب {client} مدفوع حتى اليوم | سجّل دفعته التالية في خطته. |

- [ ] **Step 1: Failing tests**:
  - **Targets:**
    - `targets are written stamped as coach with linkId, coachName and setAt, and the head moves`;
    - `kcal 700 → 400`; `fat 401 → 400`; `a 281-character note → 400`; `protein 120.5 → 400`;
    - `clear writes nulls, not a tombstone` (`doc.deleted === false && doc.kcal === null`);
    - `a push "Coach Karim set your nutrition targets" once a setAt`; `a clear pushes nothing`;
    - `targets on an ended link → 403 notLinked`.
  - **Paid-until dates:**
    - `localNine('2026-12-01', 'Africa/Cairo') === Date.UTC(2026, 11, 1, 7)`;
    - `paid-until 1 Dec set on 20 Nov reminds 26 Nov 09:00 Cairo, then 1 Dec 09:00`;
    - `set on 28 Nov: only the day's reminder`; `set on 1 Dec at 10:00: none`;
    - `the client's zone is used; without it the coach's; without both UTC`;
    - `across New York's DST end (1 Nov 2026): 09:00 EST on 3 Nov`
      (`'2026-11-03'` → `Date.UTC(2026, 10, 3, 14)`);
    - `'2026-02-30' → 400`; `three years ahead → 400`;
    - `{until: null} clears the four fields`.
  - **Paid-until reminders:**
    - `the scheduler pushes both sides once a stage` (run twice → client 1, coach 1);
    - `Mona hears "Coaching with Coach Karim is paid until Dec 1" and Karim "Mona's coaching is paid until Dec 1"`;
    - `the Arabic date reads "1 ديسمبر"`;
    - `due 13 h ago → skipped, next stage set`; `an ended link's paid reminder is cleared, nothing sent`;
    - `a re-made link carries no paidUntil` (in `coach.test.ts`: end, re-accept, `!('paidUntil' in link)`).
- [ ] **Step 2: Run** `npm --prefix functions test`. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `npm --prefix functions test` and `npm --prefix functions run build`. Expected: PASS.
- [ ] **Step 5: Commit** `Nutrition targets and paid-until on the server, with their pushes and reminders (coach-5 T3)`.

### Task 4: Rules for comments, targets and videos

**Files:**
- Modify:
  - `firestore.rules`, `storage.rules` (and its header comment);
  - `tool/firestore_rules_test/rules.test.mjs`, `tool/firestore_rules_test/storage.test.mjs`;
  - `lib/services/cloud/cloud_data_eraser.dart`:
    - `collections` gains `'comments'` and `'coachTargets'`;
    - `coachCollections` gains `'videos'` (the records). Task 6 adds the files;
  - `lib/services/cloud/fake_sync_remote.dart` (`syncedCollections` gains both);
  - `test/cloud/cloud_data_eraser_test.dart`, `test/cloud/firebase_config_test.dart`.

**Interfaces:**
- Produces:
  - `syncedCollection` gains `'comments'` and `'coachTargets'`.
  - `ofLinkGeneration(client)` becomes `ofLinkGeneration(client, field)`, and `checkins` passes
    `'submittedAt'`. The generic read's coach branch gains:
    - `|| collection == 'comments' && resource.data.get('linkId', '') == request.auth.uid + '_' + userId && ofLinkGeneration(userId, 'createdAt')`
    - `|| collection == 'coachTargets' && resource.data.get('linkId', '') == request.auth.uid + '_' + userId && ofLinkGeneration(userId, 'setAt')`
  - `function validCoachFields(collection, userId)` checks `request.resource.data` and is true for any
    other collection or for a tombstone (`data.deleted == true`). It is called with `&&` from the
    generic create and update, beside `validPhotoFields`.
    - `comments`:
      - `linkId` a string with `linkId == linkId.split('_')[0] + '_' + userId` and size ≤ 257;
      - `targetKind in ['workout','checkin','video']`;
      - `targetId` a string of 1–128 characters;
      - `exerciseId` absent, null or a string ≤ 128;
      - `authorUid` a string of 1–128 characters;
      - `text` a string of 1–2000 characters;
      - `createdAt` an int with `notFromTheFuture`.
    - `coachTargets`:
      - `docId == 'current'`;
      - the keys are only the nine fields plus bookkeeping;
      - the numbers are int or null, and `note` is a string ≤ 280 or null.
  - `match /users/{userId}/videos/{id}`:
    - `allow read: if isOwner(userId) || coachOf(userId) && resource.data.linkId == request.auth.uid + '_' + userId && resource.data.sentAt >= get(…coachLinks/$(request.auth.uid + '_' + userId)).data.createdAt;`
    - `allow create: if isOwner(userId) && validVideo(userId, id, request.resource.data);`
      `validVideo` checks:
      - `id.matches('^[A-Za-z0-9-]{1,64}$')`;
      - the keys are only `linkId`, `exerciseId`, `sessionId`, `setId`, `note`, `bytes`,
        `durationMs`, `sentAt`;
      - `linkId` is `{coach}_{userId}` with `activeLink(coach, userId)`;
      - `exerciseId` a string 1–128; `sessionId` and `setId` absent or a string ≤ 128;
      - `note` absent or a string ≤ 500;
      - `bytes` an int with 0 < bytes < 26214400;
      - `durationMs` an int with 0 < durationMs ≤ 61000;
      - `sentAt == request.time`.
    - No owner update. The generic owner delete stays: a client deletes their video, and erase uses it.
  - Storage `match /users/{userId}/videos/{file}`:
    - `allow create: if isOwner(userId)` and also:
      - `file.matches('^[A-Za-z0-9-]{1,64}\\.mp4$')`;
      - `request.resource.size > 0 && request.resource.size < 25 * 1024 * 1024`;
      - `request.resource.contentType == 'video/mp4'`;
      - `request.resource.metadata.linkId == coach + '_' + userId`, where `coach` is the metadata's
        first half, with `activeLink(coach, userId)`;
      - `(!firestore.exists(…/coaches/$(coach)) || firestore.get(…/coaches/$(coach)).data.get('videoBytes', 0) + request.resource.size <= 42949672960)`.
    - No update. The owner may get, list and delete.
    - The coach may get while `activeLink(request.auth.uid, userId)` and the record
      `users/{userId}/videos/$(file.split('[.]')[0])` exists with his `linkId` and no `removedAt`.

- [ ] **Step 1: Failing rules tests**:
  - **Comments:**
    - `the owner writes a stamped one`;
    - `the linked coach reads one of his link in a filtered list (linkId, targetId, createdAt >= link)`;
    - `not one of another link`; `not one from before the link was re-made`; `not after the link ends`;
    - `the coach can't write one`;
    - `text '' or 2001 characters refused`;
    - `targetKind 'chat' refused`;
    - `a comment with authorUid = the coach is still written by the owner (a re-upload)`;
    - `a tombstone is written`.
  - **coachTargets:**
    - `the coach reads current of his link and generation`;
    - `not with another linkId`;
    - `the owner writes it back unchanged (a re-upload)`;
    - `docId 'other' refused`;
    - `kcal 'lots' refused`.
  - **Videos:**
    - `the owner creates a record with sentAt == request.time for her active link`;
    - `refused: no active link`; `27 MB bytes`; `durationMs 90000`; `an extra key 'pinned'`;
      `sentAt as an int`;
    - `the owner can't update one (pinned: true refused)`;
    - `the owner deletes one`;
    - `the coach reads his link's; not another link's; not an earlier generation's; not after the end`;
    - `the coach can't create, update or delete`.
  - **The link:** `the client can't set paidUntil on her link`.
  - **Storage:**
    - `the owner uploads a 6 MB video/mp4 with linkId metadata`;
    - `refused: 26 MB`; `image/jpeg`; `no metadata`; `a stranger's linkId`;
    - `over quota (coaches/c1.videoBytes = 40 GiB − 1 MB, a 6 MB upload)`;
    - `an overwrite`;
    - `the coach reads a video whose record is his`;
    - `refused: removedAt set`; `link ended`; `a stranger`.
  - **Dart:**
    - `eraseUserData deletes comments, coachTargets and videos records`;
    - `the eraser's collections match syncedCollection()`;
    - `firebase_config_test`'s allow checks pass;
    - `the indexes declare comments (linkId, targetId, createdAt), videos (linkId, sentAt desc) and a collection-group expiresAt on videos`.
- [ ] **Step 2: Run** `npm --prefix tool/firestore_rules_test run test:emulator` and
  `flutter test test/cloud/cloud_data_eraser_test.dart test/cloud/firebase_config_test.dart`.
  Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** both. Expected: PASS.
- [ ] **Step 5: Commit** `Rules: comments and targets by link and generation, form-check videos and their quota (coach-5 T4)`.

### Task 5: Comments and coach targets in SQLite (schema v10)

**Files:**
- Create:
  - `lib/models/comment.dart`, `lib/models/coach_targets.dart`;
  - `lib/db/repositories/comment_repository.dart`, `lib/db/repositories/coach_targets_repository.dart`;
  - `lib/state/comment_store.dart`, `lib/state/coach_targets_store.dart`.
- Modify:
  - `lib/db/schema.dart` (`version = 10`);
  - `lib/db/database_helper.dart` (migration `10`);
  - `lib/services/cloud/sync_schema.dart`: `SyncEntity.comment`, `SyncEntity.coachTarget`, with
    `_comment` and `_coachTarget` after `_checkin`;
  - `lib/state/sync_controller.dart` (reload both after a pull);
  - `lib/main.dart`, `test/support/harness.dart`, `test/db/schema_snapshot.dart`.
- Test: `test/db/migration_test.dart`, `test/models/comment_test.dart`, `test/models/coach_targets_test.dart`,
  `test/state/comment_store_test.dart`, `test/cloud/sync/sync_schema_test.dart`, `test/cloud/sync/sync_engine_pull_test.dart`

**Interfaces:**
- Produces:
  - `enum CommentKind { workout, checkin, video }`. The names are the server's strings.
  - `class CommentTarget { final CommentKind kind; final String id; final String? exerciseId; }`
    - `String get pushKey` (`'{kind}:{id}'`);
    - `static CommentTarget? fromPushKey(String key)`, split at the first `:`, null for an unknown kind;
    - equality on `kind` and `id` only. One thread per workout.
  - `class Comment { final String id, linkId, authorUid, text; final CommentTarget target; final DateTime createdAt; }`
    - `toRow()` / `fromRow()`;
    - `static Comment? fromFields(String id, Map<String, Object?> fields)`, for the coach's Firestore
      reads: `SyncCodec.fieldsToRow` then `fromRow`, null when required fields are missing;
    - `bool byCoach(CoachLink link) => authorUid == link.coachUid`.
  - `class CoachTargets { final String linkId, coachUid, coachName; final int? kcal, protein, carbs, fat; final String? note; final DateTime setAt; }`
    - `bool get isSet => kcal != null`;
    - `bool showsFor(CoachLink link) => isSet && link.active && link.id == linkId && !setAt.isBefore(link.createdAt)`;
    - `toRow`, `fromRow`, `fromFields`.
  - Table `comments`:
    - columns `id TEXT PRIMARY KEY, updated_at INTEGER, link_id TEXT NOT NULL, target_kind TEXT NOT NULL,
      target_id TEXT NOT NULL, exercise_id TEXT, author_uid TEXT NOT NULL, text TEXT NOT NULL,
      created_at INTEGER NOT NULL`;
    - index `comments_target (target_id, created_at)`.
  - Table `coach_targets`: `id TEXT PRIMARY KEY, updated_at INTEGER, link_id TEXT NOT NULL,
    coach_uid TEXT NOT NULL, coach_name TEXT NOT NULL DEFAULT '', kcal INTEGER, protein INTEGER,
    carbs INTEGER, fat INTEGER, note TEXT, set_at INTEGER NOT NULL`.
  - Migration 10: `Schema.newTables(10)`, `Schema.addedIndexes(10)`, `SyncTriggers.drop(9)`,
    `SyncTriggers.create(10)`.
  - `_comment`:
    - collection `comments`;
    - fields (since 10) `linkId`, `targetKind`, `targetId`, `exerciseId`, `authorUid`, `text`,
      `createdAt`; required are `linkId`, `targetKind`, `targetId`, `authorUid`, `text`, `createdAt`;
    - `rule: 'Created once by its author (the client, or the coach function as coach); never edited.'`;
    - not `bodyData`.
  - `_coachTarget`:
    - collection `coachTargets`, `singletonId: 'current'`;
    - fields `linkId`, `coachUid`, `coachName`, `kcal`, `protein`, `carbs`, `fat`, `note`, `setAt`;
    - `rule: 'Written by the coach function only; the phone keeps what it pulls.'`;
    - not `bodyData` (spec Goal 7: it reaches the client without body-data consent).
  - `class CommentRepository { Future<void> insert(Comment c); Future<List<Comment>> all(); }`
  - `class CommentStore extends ChangeNotifier`:
    - `List<Comment> thread(String linkId, CommentTarget t)`, oldest first;
    - `Comment? newestFromCoach(CoachLink link)`;
    - `int countFor(String linkId, CommentTarget t)`;
    - `Future<void> add(Comment c)`; `Future<void> load()`.
  - `class CoachTargetsStore extends ChangeNotifier { CoachTargets? get current; Future<void> load(); }`
  - `SyncController` takes `CommentStore? comments, CoachTargetsStore? coachTargets` and reloads them
    when a pull changed `SyncEntity.comment` or `SyncEntity.coachTarget`, as it does `checkins`.

- [ ] **Step 1: Failing tests**:
  - **Migration and schema:**
    - `a v9 database migrates to v10 with empty comments and coach_targets tables and their triggers`
      (trigger parity with a fresh v10);
    - `fresh v10 matches the snapshot`.
  - **Models:**
    - `a comment round-trips through rowToFields/fieldsToRow`;
    - `Comment.fromFields without createdAt → null`;
    - `CommentTarget.fromPushKey('workout:s1') and 'chat:x' → null`;
    - `an exercise comment is in its workout's thread`.
  - **Store:**
    - `inserting a comment queues one outbox row`;
    - `thread is oldest first and only that link and target`;
    - `newestFromCoach skips the client's own`.
  - **Pull:**
    - `a pulled coachTargets/current written by 'coach' lands in the singleton row and reloads the store`;
    - `a pulled comment by deviceId 'coach' lands and the store reloads`.
  - **Targets:** `CoachTargets.showsFor is false for an ended link, another link, a setAt before the link and a clear`.
- [ ] **Step 2: Run** the six test files. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** them plus `flutter test test/db test/cloud`. Expected: PASS.
- [ ] **Step 5: Commit** `Comments and coach targets: synced tables, schema v10 (coach-5 T5)`.

### Task 6: The app's API, link fields, threads and video services

**Files:**
- Create:
  - `lib/models/form_video.dart`;
  - `lib/services/cloud/comment_threads.dart` (interface, Firestore, fake);
  - `lib/services/cloud/form_videos.dart` (interface, Firebase, fake).
- Modify:
  - `lib/models/coach_link.dart` (`checkinOpen`, `checkinOpenAt`, `paidUntil`, `paidNote`);
  - `lib/services/cloud/coach_api.dart`;
  - `lib/services/cloud/coach_links.dart` (`FakeCoachApi`);
  - `lib/state/coach_controller.dart`;
  - `lib/services/cloud/cloud_data_eraser.dart` (wires `FormVideos.deleteAll`);
  - `lib/main.dart`, `test/support/harness.dart` (`commentThreads`, `formVideos` parameters).
- Test: `test/cloud/coach_api_test.dart`, `test/models/coach_link_test.dart`, `test/cloud/comment_threads_test.dart`,
  `test/cloud/form_videos_test.dart`, `test/state/coach_controller_test.dart`

**Interfaces:**
- Consumes: the routes and codes of Tasks 1–3; `Comment.fromFields` and `CommentTarget` (Task 5).
- Produces:
  - **`CoachLink`** gains:
    - `final String? checkinOpen; final DateTime? checkinOpenAt;`
    - `final DateTime? paidUntil` (local midnight of the stored date);
    - `final String? paidNote`;
    - parsed in `fromJson`, kept by `copyWith` and `==`.
  - **`FormVideo`**:
    - `class FormVideo { final String id, linkId, exerciseId; final String? sessionId, setId, note; final int bytes, durationMs; final DateTime sentAt; final DateTime? seenAt, expiresAt, removedAt; final bool pinned; }`;
    - `fromJson`, with timestamps converted first (P20).
  - **`CommentThreads`**: `abstract interface class CommentThreads { Stream<List<Comment>> watch(String clientUid, String linkId, CommentTarget target, {required DateTime since}); }`
    - Firestore: a snapshot query `linkId ==`, `targetId ==`, `createdAt >= since ms`,
      `orderBy createdAt`, limit 300, live docs only.
    - `FakeCommentThreads` reads `FakeSyncRemote`'s `comments`, re-reads on its `newestChange`, and
      refuses (permission-denied, then done, as M7) a coach whose link isn't active.
  - **`FormVideos`**: `abstract interface class FormVideos`
    - `Future<void> upload(String uid, String videoId, File file, {required String linkId})`:
      `video/mp4`, `customMetadata {linkId}`;
    - `Future<void> create(String uid, FormVideo v)`, with `sentAt` written as `serverTimestamp()`;
    - `Future<void> delete(String uid, String videoId)`: the file, then the record;
    - `Future<int> deleteAll(String uid)`;
    - `Stream<List<FormVideo>> mine(String uid, String linkId)`;
    - `Stream<List<FormVideo>> ofClient(String clientUid, String linkId, {required DateTime since})`;
    - `Future<File> download(String uid, String videoId, File into)`.
    - Firebase: both streams are `linkId ==` `orderBy sentAt desc` limit 100. `ofClient` also
      filters `sentAt >= since` (a Timestamp): the rules deny the coach's list without it (R5).
      `download` is `writeToFile`.
    - `FakeFormVideos` enforces Task 4's reads and the 25 MB cap, and logs `uploads`.
    - Failures throw `PhotoStorageException` (Storage) or `SyncRemoteException` (Firestore).
  - **`CoachApi`** gains:
    - `addComment(String clientUid, CommentTarget t, String text) → Future<String>`;
    - `openVideo(String clientUid, String videoId) → Future<({DateTime seenAt, DateTime? expiresAt})>`;
    - `pinVideo(String clientUid, String videoId, {required bool pinned}) → Future<({bool pinned, DateTime? expiresAt})>`;
    - `setNutritionTargets(String clientUid, ({int kcal, int protein, int carbs, int fat, String? note})? t) → Future<void>`.
      `null` posts `{clear: true}`;
    - `setPaidUntil(String clientUid, {required DateTime? until, String? note}) → Future<void>`.
      It posts `until` as `yyyy-MM-dd` with `DateFormat('yyyy-MM-dd', 'en')`.
  - **New `CoachApiError`s**, with copy:
    - `tooManyComments`: "You've written 100 comments to {0} today. Try again tomorrow.";
      it takes the name, so `messageFor` gains an optional name;
    - `targetGone`: "That isn't there any more.";
    - `videoGone`: "That video isn't available any more.";
    - `tooManyPinned`: "You can keep 10 videos per client. Unpin one first.".
  - **`FakeCoachApi`**:
    - `addComment` writes into its `remote` as device `coach` (as its accept does) and logs `comments`;
    - `openVideo`/`pinVideo` change `FakeFormVideos`' record and log `opened`/`pins`;
    - `setNutritionTargets` writes `coachTargets/current` as `coach`;
    - `setPaidUntil` changes `FakeCoachLinks`' link.
  - **`CoachController`** gains the same five methods. Each returns null or false on error, with
    `error` set.

- [ ] **Step 1: Failing tests**:
  - **API:**
    - `addComment posts {kind:'workout', targetId:'s1', exerciseId:null, text}`;
    - `setNutritionTargets(null) posts exactly {clear:true}`;
    - `setPaidUntil posts until '2026-12-01' (Arabic locale on)`;
    - each new error code maps;
    - `pinVideo 409 tooManyPinned maps`.
  - **Link:** `CoachLink parses paidUntil '2026-12-01' as local Dec 1, checkinOpenAt from ms`.
  - **Threads:**
    - `FakeCommentThreads: the coach sees his link's comments since the link began, live, and is refused after the end`.
  - **Videos:**
    - `FakeFormVideos: a coach of another link is refused`;
    - `upload over 25 MB throws`;
    - `deleteAll removes files and records`.
  - **Eraser:** `eraseUserData deletes video files too`.
- [ ] **Step 2: Run** the five test files. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** them. Expected: PASS.
- [ ] **Step 5: Commit** `Comments, videos, targets and paid-until in the app's API and services (coach-5 T6)`.

### Task 7: Comment threads on both sides

**Files:**
- Create: `lib/widgets/comment_thread.dart`, `lib/screens/coach/thread_screen.dart`, `lib/widgets/coach_comment_card.dart`
- Modify:
  - `lib/app_routes.dart`:
    - `coachThread = '/coach/thread'`, with args `{linkId, kind, targetId, exerciseId?}`, guarded
      `{signedIn, backupOn, coach}` around `ClientLinkGate`;
    - `thread = '/thread'`, with args `{linkId, kind, targetId}`, guarded `{signedIn, backupOn, coach}`.
  - `lib/services/push/push_route.dart`;
  - `lib/screens/coach/client_workout_screen.dart` (**Comment**, and a comment icon on each exercise);
  - `lib/screens/coach/coach_checkin_screen.dart` (**Comment**);
  - `lib/widgets/session_tile.dart`: `showSessionDetail` gets a "Comments from Coach {0} ({1})" row
    when the local thread has comments;
  - `lib/screens/home_screen.dart` (the card under `CoachCheckinCard`);
  - the Arabic catalog.
- Test: `test/widgets/comment_thread_test.dart`, `test/screens/coach/thread_screen_test.dart`,
  `test/widgets/coach_comment_card_test.dart`, `test/services/push/push_route_test.dart`, `test/widgets/push_links_test.dart`

**Interfaces:**
- Consumes:
  - `CommentThreads.watch` and `CoachApi`/`CoachController.addComment` (Task 6);
  - `CommentStore` (Task 5), `MyCoach`, `CoachGate`, `SyncController.status`, `ClientLinkGate`.
- Produces:
  - `CommentThread`:
    `CommentThread({required Stream<List<Comment>> comments, required String myUid, required CoachLink link, required Map<String, String> exerciseNames, required Future<String?> Function(String text, String? exerciseId)? send, String? exerciseId})`.
    - The list is oldest first. Each comment shows "Coach {0}" or the client's name, the time
      (`DateFormat.MMMd()` plus `jm`) and "On {exercise}" for one with `exerciseId`.
    - The composer has a 2000-character counter.
    - `send` null means read-only: "This coaching has ended. The thread stays here to read.".
    - `send` returns an error line or null. On error, the text stays in the field.
    - The thread is a `StreamProvider<List<Comment>?>` above the list (spec §9).
  - `ThreadScreen({required String linkId, required CommentTarget target})`. It picks its side by the
    signed-in uid against the link's halves.
    - **Coach side:**
      - the stream is `CommentThreads.watch(…, since: link.createdAt)`;
      - send is `CoachController.addComment`;
      - the header names the target: "{0}'s workout on {1}", "{0}'s check-in on {1}" or
        "{0}'s form check".
    - **Client side:**
      - the stream comes from `CommentStore.thread`, mapped to a stream through its notifier;
      - send inserts `Comment(id: uuid, linkId, target, authorUid: me, text, createdAt: clock.now())`
        and calls `sync.runNow()`;
      - it is refused with the `otherPhoneBacksUp` line when `SyncController.status == BackupStatus.otherPhone`;
      - it is read-only when `MyCoach` isn't `HasCoach` with this `linkId`.
  - `CoachCommentCard` on Home shows "Coach {0} commented on your {1}" and **Open**. It holds the
    newest coach comment, of the active link, newer than the prefs mark `coach.comments.seen.<uid>`
    (ms). Opening the thread sets the mark.
  - `pushRoute` rows:

| Case | Pages | Notice |
|---|---|---|
| coach, `commentReply` | `coachClient {linkId}`, `coachThread {linkId, kind, targetId}` (from `fromPushKey(targetId)`) | — |
| client, `commentAdded`, link not `me`'s | `myCoach` | `ended` |
| client, `commentAdded` | `thread {linkId, kind, targetId}` | — |

    Both kinds join `needsTarget`. A `targetId` that `fromPushKey` can't read gives null.

- [ ] **Step 1: Failing tests**:
  - **Widget:**
    - `the coach's comment and the client's reply show in order with their names`;
    - `an exercise comment shows "On Bench Press"`;
    - `a failed send keeps the text and shows the line`;
    - `read-only shows the ended line and no field`.
  - **Coach screen:**
    - `the coach's Comment on a workout calls addComment(kind workout, targetId s1)`;
    - `the exercise icon presets exerciseId`;
    - `a reply arriving in the fake shows without a reload`.
  - **Client screen:**
    - `a reply is stored locally with linkId, authorUid and queued, and shows at once`;
    - `offline: the reply is still stored` (no network check);
    - `on a phone that doesn't back up: refused with the line, nothing stored`;
    - `after End coaching: read-only`.
  - **Entry points:**
    - `the workout sheet shows "Comments from Coach Karim (2)" and opens the thread`;
    - `no row without comments or with the gate off`.
  - **Card:**
    - `Home shows the newest coach comment and Open marks it seen`;
    - `none for the client's own reply`.
  - **Routes:**
    - one test per new row;
    - `commentAdded with targetId 'chat:x' → null`.
  - **Taps:**
    - `a tapped commentAdded cold start waits for the gate and opens the thread`;
    - `a commentReply banner's Open lands on the thread over the client page`.
  - **Arabic:** `Arabic at text scale 2.0 on 320×568: the composer's Send reachable` (both sides) and
    `the Home card's Open reachable`.
- [ ] **Step 2: Run** the five test files. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** the five test files, plus `flutter test test/screens/coach test/widgets/session_tile_test.dart test/screens/home_screen_test.dart test/l10n`.
  Expected: PASS.
- [ ] **Step 5: Commit** `Comment threads on a workout, a check-in or a video, both sides (coach-5 T7)`.

### Task 8: The client sends a form check

**Files:**
- Create:
  - `lib/services/video_compressor.dart` (interface, plugin, fake);
  - `lib/services/cloud/form_check_sender.dart`;
  - `lib/widgets/form_check_sheet.dart`.
- Modify:
  - `pubspec.yaml` (`video_compress` exact), `docs/plan/decisions.md`;
  - `lib/widgets/session/exercise_menu.dart` (`ExerciseMenuChoice.formCheck`, shown when `showFormCheck`);
  - `lib/widgets/session/exercise_card.dart` (handles it);
  - `lib/widgets/session_tile.dart` (the exercise header's **Send a form check**);
  - `lib/screens/coach/my_coach_screen.dart` (a **Form checks** section from `FormVideos.mine`);
  - `lib/screens/coach/thread_screen.dart`: the client's video header plays the local file, or
    downloads her own copy when the local one is gone;
  - `lib/main.dart` (clears `temp/coach_videos` at launch), `test/support/harness.dart`, the Arabic catalog.
- Test: `test/cloud/form_check_sender_test.dart`, `test/widgets/form_check_sheet_test.dart`,
  `test/widgets/session/exercise_menu_test.dart`, `test/screens/coach/my_coach_screen_test.dart`

**Interfaces:**
- Consumes:
  - `FormVideos.upload/create/mine/download/delete` (Task 6);
  - `ImagePicker.pickVideo`, `NetworkWatch.isOnline`, `SyncController.status`, `MyCoach`.
- Produces:
  - **`VideoCompressor`**:
    - `class CompressedVideo { final File file; final int bytes; final Duration duration; }`;
    - `abstract interface class VideoCompressor { Future<Duration?> durationOf(File f); Future<CompressedVideo> to720p(File source); }`;
    - `PluginVideoCompressor` uses `VideoCompress.compressVideo(quality: VideoQuality.Res1280x720Quality, includeAudio: true)`;
    - `FakeVideoCompressor` returns the source with a set duration.
  - **`FormCheckSender`**:
    `FormCheckSender({required FormVideos videos, required VideoCompressor compressor, required Directory documents, required bool Function() otherPhoneBacksUp, required Future<bool> Function() online})`.
  - `Future<String> send(String uid, String linkId, File source, {required String exerciseId, String? sessionId, String? setId, String? note})`
    runs in this order:
    1. `otherPhoneBacksUp` → `CoachApiException(otherPhoneBacksUp)`;
    2. offline → `offline`;
    3. `durationOf` > 60 s → `FormCheckError.tooLong`;
    4. compress;
    5. bytes ≥ 25 MiB → `FormCheckError.tooBig`;
    6. copy to `documents/form_checks/{id}.mp4`;
    7. `upload`;
    8. `create`.

    On any failure after step 6, the local copy is deleted and no record exists. It returns the id.
    `enum FormCheckError { tooLong, tooBig }`, with copy:
    - tooLong: "Form checks are up to 60 seconds. Trim it or record a shorter one.";
    - tooBig: "That video is still over 25 MB after shrinking. Record a shorter one.".
  - `Future<FormVideoSent?> showFormCheckSheet(BuildContext context, {required String exerciseId, required String exerciseName, String? sessionId, String? setId})`:
    - **Record** uses `pickVideo(source: camera, maxDuration: 60 s)`; **Choose a video** uses the gallery;
    - there is an optional note (500 characters);
    - the line "Your coach's copy is deleted 30 days after they first watch it, unless they keep it. Yours stays on this phone.";
    - **Send to Coach {0}** shows progress while compressing and uploading;
    - afterwards it shows "Sent. Coach {0} will see it shortly.".
    - Shown only with the gate on and `HasCoach`.
  - **Live workout:** the exercise ⋮ menu's **Record form check** passes the card's newest logged
    set's id. **Finished workout:** the sheet passes the session id.
  - **My coach › Form checks**: a list, newest first, of "{exercise} · {date}", with "Seen by your
    coach", "Kept by your coach" or "Removed from your coach's side". Tapping one opens
    `AppRoutes.thread` with kind `video`. **Delete** calls `FormVideos.delete` and the local file.
  - The `video_compress` entry in `decisions.md` says why:
    - the platform encoders (AVAssetExportSession and MediaCodec), so no FFmpeg binary;
    - 720p output;
    - a maintained Flutter plugin.

- [ ] **Step 1: Failing tests**:
  - **Sender:**
    - `a 42 s video is compressed, kept locally, uploaded with linkId and recorded`
      (`videos.uploads.single.linkId == 'c1_u1'`; the record's `durationMs == 42000`);
    - `75 s → tooLong, nothing uploaded`;
    - `26 MB after compressing → tooBig, nothing uploaded, no local copy`;
    - `offline → offline, nothing written`;
    - `another phone backs up → otherPhoneBacksUp, nothing written`;
    - `a failed upload leaves no record and no local copy`;
    - `a failed record write after the upload leaves the file for the sweep and no local copy`.
  - **Sheet:**
    - `the retention line shows`;
    - `Send shows progress then the sent line`;
    - `no coach: the menu row is hidden`;
    - `gate off: hidden`.
  - **Menu:** `Record form check passes the newest logged set's id`.
  - **My coach:**
    - `My coach lists form checks with Seen and Kept labels`;
    - `Delete removes the record, the file and the local copy`;
    - `a removed one says "Removed from your coach's side" and still plays from the phone`.
  - **Arabic:** `Arabic at text scale 2.0 on 320×568: Send reachable in the sheet` and
    `Form checks reachable in My coach`.
- [ ] **Step 2: Run** the four test files. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** the four test files, plus `flutter test test/screens/active_session_screen_test.dart test/l10n`.
  Expected: PASS.
- [ ] **Step 5: Commit** `Client records a form check and sends it to the coach (coach-5 T8)`.

### Task 9: The coach watches form checks

**Files:**
- Create: `lib/screens/coach/client_videos_tab.dart`, `lib/screens/coach/coach_video_screen.dart`
- Modify:
  - `lib/screens/coach/client_screen.dart`: a sixth tab, **Videos**, between Check-ins and Plan.
    The `tab` argument takes `'videos'` and `'plan'` too;
  - `lib/app_routes.dart`: `coachVideo = '/coach/video'`, with args `{linkId, videoId}`, guarded
    `{signedIn, backupOn, coach}` around `ClientLinkGate`;
  - `lib/services/push/push_route.dart`, the Arabic catalog.
- Test: `test/screens/coach/client_videos_test.dart`, `test/screens/coach/coach_video_screen_test.dart`,
  `test/services/push/push_route_test.dart`

**Interfaces:**
- Consumes:
  - `FormVideos.ofClient/download` and `CoachController.openVideo/pinVideo` (Task 6);
  - `CommentThread` and `CommentThreads` (Task 7).
- Produces:
  - `ClientVideosTab({required ClientSummary client, required String name})` lists the videos
    newest first:
    - each row shows "{exercise} · {date}" with a "New" chip when it has no `seenAt`, a pin mark, and
      "Removed {date}" for a removed one;
    - the empty line is "{0} hasn't sent a form check yet.";
    - it reads `ofClient(…, since: link.createdAt)` live.
  - `CoachVideoScreen({required ClientSummary client, required String videoId})`:
    - it downloads into `temp/coach_videos/{videoId}.mp4` and plays it with `VideoPlayerController.file`;
    - it deletes the file in `dispose`;
    - it calls `openVideo` once, when the record has no `seenAt`;
    - **Keep this video** / **Stop keeping** call `pinVideo`, with the line "Kept until you stop
      keeping it." or "Deleted on {0} unless you keep it.";
    - below it is the video's thread (`CommentThread`, kind `video`);
    - removed or missing: "This video isn't available any more." with the thread still there;
    - offline: the offline line and **Try again**.
  - `pushRoute` row: coach, `videoSent` → `coachClient {linkId, tab:'videos'}`,
    `coachVideo {linkId, videoId: targetId}`. It joins `needsTarget`.

- [ ] **Step 1: Failing tests**:
  - **Tab:**
    - `the tab lists two videos newest first with New on the unseen one`;
    - `a new video appears without a reload`;
    - `a video of the previous link generation isn't listed`.
  - **Video screen:**
    - `opening an unseen video plays it and calls openVideo once` (`api.opened == ['v1']`; reopening → still one);
    - `Keep this video calls pinVideo(pinned: true) and shows "Kept until you stop keeping it."`;
    - `tooManyPinned shows its line`;
    - `a removed video shows the line and its thread`;
    - `the downloaded file is gone after the screen closes`.
  - **Tab argument:** `tab: 'videos' opens on Videos`.
  - **Route:**
    - `the videoSent row`;
    - `videoSent without targetId → null`;
    - `a videoSent banner's Open lands on the video over the Videos tab` (in `push_links_test.dart`).
  - **Arabic:** `Arabic at text scale 2.0 on 320×568: Keep this video reachable`.
- [ ] **Step 2: Run** the three test files and `test/widgets/push_links_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** those, plus `flutter test test/screens/coach test/l10n`. Expected: PASS.
- [ ] **Step 5: Commit** `Coach watches a form check, keeps it, and replies (coach-5 T9)`.

### Task 10: Nutrition targets from the coach

**Files:**
- Create: `lib/screens/coach/nutrition_targets_sheet.dart`, `lib/widgets/coach_targets_card.dart`
- Modify:
  - `lib/screens/coach/client_plan_tab.dart`: a **Nutrition** section showing the client's current
    targets from a coach read of `coachTargets/current`, with **Set targets**;
  - `lib/services/cloud/client_data.dart`: `ClientCollection.coachTargets`. The coach reads it with
    `whereEqualsNewest(client, 'coachTargets', 'linkId', linkId, orderBy: 'setAt', atLeast: link.createdAt ms, limit: 1)`,
    because the rules deny the list without the generation floor (R5). `FakeClientData` allows
    `coachTargets` only that way, as it does `checkins`;
  - `lib/screens/nutrition_screen.dart` (the card above the computed numbers);
  - `lib/services/push/push_route.dart`, the Arabic catalog.
- Test: `test/screens/coach/nutrition_targets_sheet_test.dart`, `test/widgets/coach_targets_card_test.dart`,
  `test/screens/nutrition_screen_test.dart`, `test/screens/coach/client_plan_test.dart`, `test/services/push/push_route_test.dart`

**Interfaces:**
- Consumes:
  - `CoachController.setNutritionTargets` (Task 6);
  - `CoachTargetsStore` and `CoachTargets.showsFor` (Task 5);
  - `MyCoach`, `NutritionCalculator`.
- Produces:
  - `showNutritionTargetsSheet(BuildContext context, ClientSummary client, {CoachTargets? current})`:
    - kcal, protein, carbs and fat as whole numbers, with the ranges checked on the phone and the
      lines "Between 800 and 6000 kcal." and "Up to {0} g.";
    - a note of 280 characters;
    - the line "{0} sees these on their Nutrition screen, from you, read-only.";
    - **Save** and **Clear targets**.
  - `CoachTargetsCard` on Nutrition, shown when `CoachTargetsStore.current?.showsFor(myLink)`:
    - "From Coach {0}" with kcal, protein, carbs and fat and the note;
    - "Set {0}" (`DateFormat.MMMd()`);
    - no edit control; the lifter's own numbers stay below, unchanged.
  - `pushRoute` row: client, `targetsChanged` → `nutrition {}`. When the link is not `me`'s:
    `myCoach` with `ended`.

- [ ] **Step 1: Failing tests**:
  - **Sheet:**
    - `Save posts 2200/160/220/70 with the note`;
    - `kcal 700 shows the range line and doesn't call`;
    - `Clear targets calls setNutritionTargets(null)`.
  - **Plan tab:** `the Plan tab shows the current targets and "Set targets"`.
  - **Client card:**
    - `Nutrition shows "From Coach Karim" above the computed targets, read-only`;
    - `no card after End coaching, for a clear, or with the gate off`;
    - `the lifter's own targets are unchanged by the coach's`.
  - **Route:** `targetsChanged opens Nutrition`.
  - **Arabic:** `Arabic at text scale 2.0 on 320×568: Save reachable in the sheet` and
    `the card readable on Nutrition`.
- [ ] **Step 2: Run** the five test files. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** them, plus `flutter test test/l10n`. Expected: PASS.
- [ ] **Step 5: Commit** `Coach sets nutrition targets; the client sees them on Nutrition (coach-5 T10)`.

### Task 11: Paid-until on both sides

**Files:**
- Create: `lib/screens/coach/paid_until_sheet.dart`
- Modify:
  - `lib/screens/coach/client_plan_tab.dart` (a **Payment** section);
  - `lib/screens/coach/my_coach_screen.dart` (the line under the coach);
  - `lib/services/push/push_route.dart`, the Arabic catalog.
- Test: `test/screens/coach/paid_until_sheet_test.dart`, `test/screens/coach/client_plan_test.dart`,
  `test/screens/coach/my_coach_screen_test.dart`, `test/services/push/push_route_test.dart`

**Interfaces:**
- Consumes: `CoachController.setPaidUntil` and `CoachLink.paidUntil/paidNote` (Task 6).
- Produces:
  - `showPaidUntilSheet(BuildContext context, ClientSummary client)`:
    - a date picker allowing −365…+730 days;
    - a note of 60 characters, with the hint "via InstaPay";
    - the line "You both get a reminder 5 days before and on the day. No money moves through {0}."
      (`{0}` is the app name);
    - **Save** and **Clear**.
  - Plan tab:
    - "Paid until {0}" plus " · {1}" for the note, or "No payment recorded";
    - past: "Payment ran out on {0}".
  - My coach (client): "Paid until {0}" plus " · {1}" when set. Not shown when ended.
  - `pushRoute` rows:
    - coach, `clientPaidSoon`/`clientPaidToday` → `coachClient {linkId, tab:'plan'}`;
    - client, `paidSoon`/`paidToday` → `myCoach`, with `ended` when the link is not `me`'s.

- [ ] **Step 1: Failing tests**:
  - **Sheet:** `Save posts until Dec 1 with "via InstaPay"`; `Clear posts until null`.
  - **Plan tab:**
    - `the Plan tab shows "Paid until Dec 1 · via InstaPay"`;
    - `a past date shows "Payment ran out on Nov 1"` (`withClock` on 6 Nov).
  - **My coach:**
    - `My coach shows the same line live when the link changes`;
    - `nothing after the link ends`.
  - **Routes:** one test per row.
  - **Arabic:** `Arabic at text scale 2.0 on 320×568: Save reachable`.
- [ ] **Step 2: Run** the four test files. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** them, plus `flutter test test/screens/coach test/l10n`. Expected: PASS.
- [ ] **Step 5: Commit** `Paid-until on the client page and in My coach; its reminders route (coach-5 T11)`.

### Task 12: Clients who have fallen behind come first

**Files:**
- Create: `lib/services/coach/client_flags.dart`, `lib/state/client_weeks.dart`
- Modify:
  - `lib/screens/coach/clients_screen.dart` (sorting, a flag line per row, paid-until on the row);
  - `lib/widgets/client_week_line.dart` (takes a watch from `ClientWeeks` instead of making one);
  - `lib/state/client_week_watch.dart` (`link`, `lastCheckin`);
  - the Arabic catalog.
- Test: `test/services/coach/client_flags_test.dart`, `test/state/client_weeks_test.dart`,
  `test/screens/coach/clients_screen_test.dart`

**Interfaces:**
- Consumes:
  - `ClientWeekWatch` and `ClientStats.week` (plan 2);
  - `CoachLink.checkinOpen/checkinOpenAt/paidUntil` (Task 6);
  - `SettingsController.weekStart`.
- Produces:
  - `enum ClientFlag { paidPast, checkinLate, behind, quiet, paidSoon }` (this is the display order).
  - `Set<ClientFlag> clientFlags({required CoachLink link, required ClientWeek? week, required DateTime now, required int firstWeekday})`
    applies the Decisions' thresholds:
    - `week` null (not loaded) gives only the link's flags;
    - `behind` is checked when `(now.weekday - firstWeekday) % 7 >= (DateTime.friday - firstWeekday) % 7`.
  - `List<ClientSummary> sortClients(List<ClientSummary> all, Map<String, Set<ClientFlag>> flags, String Function(ClientSummary) name)`:
    flagged first, most flags first, then by name; then the rest by name. Names are compared
    lower-cased.
  - `ClientWeekWatch(source, clientUid, {CoachLink? link})` gains `DateTime? lastCheckin`, for §5's
    "last check-in" on the row.
    - With a link, each read also takes the link's newest check-in:
      `whereEqualsNewest(client, 'checkins', 'linkId', link.id, orderBy: 'submittedAt', atLeast: link.createdAt ms, limit: 1)`.
    - That is one more single-document read, with no listener (P26).
    - The row shows "Last check-in {0}" (`relativeDay`).
  - `class ClientWeeks extends ChangeNotifier`:
    - `ClientWeeks(ClientDataSource source)`;
    - `ClientWeekWatch watchOf(CoachLink link)`;
    - `void retain(Set<String> clientUids)`, which disposes the watches of clients gone;
    - it notifies when any watch does;
    - one watch, and so one listener, per client (P26).
  - Copy:
    - `paidPast`: "Payment ran out on {0}";
    - `checkinLate`: "Check-in waiting {0}" (`plural(days, 'day')`);
    - `behind`: "{0} of {1} this week";
    - `quiet`: "No workout in {0}" (`plural(days, 'day')`), or "No workouts yet";
    - `paidSoon`: "Paid until {0}".

    Shown as one line in the warning colour, joined by " · ".

- [ ] **Step 1: Failing tests**:
  - **Flags:**
    - `quiet after 8 days without a workout; not after 6`;
    - `not quiet for a client linked 3 days ago who never trained; quiet at 8 days`;
    - `behind with a Monday week: not on Thursday (1 of 4), yes on Friday (1 of 4), not on Friday (2 of 4)`;
    - `behind with a Saturday week: only on Friday`;
    - `behind with a Sunday week: Friday and Saturday`;
    - `no program: never behind`;
    - `checkinLate at 3 days and 1 minute, not at 2 days 23 h`;
    - `paidSoon 5 days ahead, not 6; paidPast yesterday; today is paidSoon`.
  - **Sort:** `two flags before one before none, then by name`.
  - **Weeks:**
    - `ClientWeeks keeps one watch per client`;
    - `retain drops a removed client's watch` (the fake's listener count goes down).
  - **Screen:**
    - `Clients puts Mona (no workout in 9 days) above Ali (on track)`;
    - `the flag line reads "No workout in 9 days · Check-in waiting 4 days"`;
    - `a workout arriving for Mona moves her down without a reload`;
    - `the row shows "Last check-in Yesterday"; none from the previous link generation`;
    - `a paid-until changed by the coach re-sorts live`.
  - **Arabic:** `Arabic at text scale 2.0 on 320×568: a flagged row's Remove menu reachable`.
- [ ] **Step 2: Run** the three test files. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** them, plus `flutter test test/screens/coach test/widgets/client_week_line_test.dart test/l10n`.
  Expected: PASS.
- [ ] **Step 5: Commit** `Clients: who has fallen behind comes first, and why (coach-5 T12)`.

### Task 13: Two accounts with threads, videos, targets and flags; the manual steps; the spec note

**Files:**
- Modify:
  - `test/coach/two_accounts_flow_test.dart` (a sixth and a seventh `testWidgets`);
  - `test/support/fake_push_server.dart` (the eight new kinds, in English);
  - `test/support/fake_push_server_test.dart`;
  - `docs/plan/manual-steps.md`: a "Coach comments, videos, nutrition and flags (plan 5)" section;
  - the spec: a "Changed in plan 5" list after "Changed in plan 4";
  - `docs/plan/coach.md` (§1.4's pre-beta list).

**Interfaces:**
- Consumes: everything above, with the fakes, plus the earlier tests' `_Server`, `FakeCommentThreads`,
  `FakeFormVideos` and `FakeVideoCompressor`.
- Produces: `FakePushServer` mirrors the server for:
  - `commentAdded`/`commentReply`: by `deviceId` and author, within 12 h, once a comment, 30 a link
    a day;
  - `videoSent`: once a video, 10 a day;
  - `targetsChanged`: once a `setAt`, nothing for a clear;
  - `paidSoon`/`paidToday` and the coach's pair: through a `runPaidReminders(DateTime now)` the test
    calls, once a stage.

- [ ] **Step 1: Write the tests.**
  - `a workout commented, replied to and read; a form check sent, watched, kept and answered`:
    1. Link the accounts. Mona trains and finishes.
    2. Karim opens the workout and comments on Bench Press. Mona's push is tapped and the thread
       opens; she replies.
    3. Karim's banner reads "Mona replied on their workout". Open shows the reply.
    4. Mona records a 40 s form check from the live workout's menu and sends it. Karim hears
       "Mona sent a form check", opens it, and it plays. `api.opened` has one entry.
    5. He keeps it and replies in its thread. Mona sees the reply under her video in My coach › Form checks.
    6. Mona ends coaching. Her threads stay read-only, and `FakeFormVideos` refuses Karim.
  - `targets, paid-until and the falling-behind list`:
    1. Karim sets 2200 kcal. Mona's push opens Nutrition, with "From Coach Karim" above her own numbers.
    2. Karim records paid until 5 days ahead. `runPaidReminders` at 09:00 that day sends both sides
       their push.
    3. With a second client, Ali, trained today and Mona idle for 9 days, Clients lists Mona first
       with "No workout in 9 days · Paid until {date}". After Mona logs a workout she moves below Ali.
- [ ] **Step 2: Run** `flutter test test/coach/two_accounts_flow_test.dart test/support/fake_push_server_test.dart`.
  Expected: PASS. Fix what fails.
- [ ] **Step 3: Manual steps.** Owner STOPs come first, each a checkbox.
  1. **STOP, Deploy:**
     - `firebase deploy --only functions:coach,functions:coachLinkPush,functions:coachCommentPush,functions:coachVideoPush,functions:coachTargetsPush,functions:coachPaidSchedule,functions:coachVideoRetention,functions:deleteUserData -P workout-tracker-csen1114`
     - then `firebase deploy --only firestore:rules,firestore:indexes,storage -P workout-tracker-csen1114`.
     - Check that Cloud Scheduler lists `coachPaidSchedule` (every 60 minutes) and
       `coachVideoRetention` (03:00 UTC) in `europe-west1`.
     - Check that `coachVideoPush` shows "Retry on failure".
     - Check that the `comments` and `videos` indexes and the `videos.expiresAt` collection-group
       index are built.
  2. **STOP, Storage → Firestore:** the cross-service rules permission plan 4 granted still covers
     `coaches/{uid}` reads (Storage rules › the prompt to grant access, if shown).
  3. **The two-phone check.** Use coach A and client B, both on `coach_access`. B's phone is in Arabic
     for one pass.
     - A comments on B's workout. B's push opens the thread and B replies offline, then reconnects.
       A hears it once.
     - B records a 60 s form check on mobile data. A watches it, and the Videos tab shows it seen.
       A keeps it, then stops keeping it.
     - In the console, move a test video's `expiresAt` back. The next 03:00 run, or a manual run of
       the job from Cloud Scheduler, removes it. `coaches/A.videoBytes` drops.
     - A sets targets. B's push opens Nutrition.
     - A sets paid until 5 days ahead. Both phones get the push at 09:00 B-local, by moving
       `paidRemindAt` back in the console.
     - A's Clients puts an idle client first.
     - B ends coaching. A's Videos tab is empty, and B's threads read "This coaching has ended…".
- [ ] **Step 4: The spec note and the pre-beta list.**
  - "Changed in plan 5" gets one line each, from the list under "Spec conflicts and gaps this plan
    settles" below.
  - `docs/plan/coach.md` §1.4 gains these pre-beta items. The policy text itself is not edited now,
    while the feature is behind the switch:
    - `docs/legal/privacy.md` must name form-check videos: stored for the coach, deleted 30 days
      after first viewing or 60 unviewed, kept while pinned, removed when coaching ends;
    - coach comments are stored in the client's account;
    - the video quota becomes per plan in step 10.
- [ ] **Step 5: Run the whole suite:**
  - `flutter analyze`
  - `flutter test`
  - `npm --prefix functions test`
  - `npm --prefix tool/firestore_rules_test run test:emulator`

  Expected: all PASS.
- [ ] **Step 6: Commit** `Coach comments, videos, nutrition and flags: two-account flow, manual steps, spec note (coach-5 T13)`.

**Owner STOP after this plan:** do steps 1–2 of the manual section, then the two-phone check (3).

## Spec conflicts and gaps this plan settles

- §11 `comments` `target {kind, id, exerciseId?}`: flat `targetKind`, `targetId` and `exerciseId`,
  plus `linkId`. The rules and the coach's query need top-level fields.
- §6 "comment on … an exercise in it": that comment is in the workout's thread, tagged with the
  exercise (one thread per workout).
- §6 "Each comment pushes the other side and opens that thread": a push's `targetId` is
  `'{kind}:{id}'`. No comment text is in the notification.
- Comments' authorship isn't checked by rules on the client's own copy, because a re-upload after Back
  up & sync comes back on must pass. Pushes trust only server-side facts.
- §11 `videos` "synced … with the usual stamped contract": the client writes the record once,
  straight to Firestore, and both sides read it live. It is not in SQLite, because `seenAt`,
  `pinned`, `expiresAt`, `removedAt` and `countedBytes` are server-only. The phone keeps its own
  compressed copy.
- §6 retention: plus, a video never opened goes 60 days after sending; unpinning keeps it at least 7
  days; a link's end removes the coach's copies at the next daily run.
- §6 "from a set in a workout (live or finished)": live, it is the exercise ⋮ menu (tagging the newest
  logged set); finished, the workout sheet's exercise. Both offer Record or Choose a video.
- §6 limits: 60 s is enforced on the phone and as `durationMs` ≤ 61 s in the rules. 25 MB and
  `video/mp4` are enforced in Storage rules. The server doesn't decode videos.
- §10/§11 `usage {…, videoBytes, …}`: `coaches/{uid}.videoBytes` is top level, outside the monthly
  `usage` that imports rewrite. It is counted from the object's real size, and is 40 GB until step 10.
- §12 functions: plus `openVideo`, since `seenAt` is server-written; and two schedules,
  `coachPaidSchedule` (hourly) and `coachVideoRetention` (daily 03:00 UTC).
- §8 "Paid-until in 5 days, and on the day | both": a pair of kinds per side, at 09:00 in the client's
  zone (else the coach's, else UTC). A date set fewer than 5 days ahead sends only the day's reminder.
- §11 `paidUntil`: a date `YYYY-MM-DD` with server-only `paidRemindAt`/`paidRemindStage`. A re-made
  link starts without one.
- Goal 7 coach targets: shown only while that link is active and in its current generation. A clear
  writes nulls, never a tombstone.
- §5 flags:
  - "no workout in 7 days" doesn't flag a client linked under 7 days ago;
  - "by Friday" means Friday or a later day of the coach's own week (Settings' week start). With a
    Saturday week that is Friday only;
  - "a check-in … not answered in 3 days" counts from `checkinOpenAt`.
- §1 Home "latest comment": the newest coach comment the client hasn't opened.
- §9 routes: `/coach/thread` and `/coach/video` for the coach, plus `/thread` for the client's threads.

**For the owner to look at:**
- The literal "by Friday" with a Saturday-start week flags only on Fridays.
- The 60-day expiry for videos the coach never opens is not in the spec.
- Videos are not synced through SQLite.
