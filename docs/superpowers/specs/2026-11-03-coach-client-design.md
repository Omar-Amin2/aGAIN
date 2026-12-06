# Coach and client: plans, live progress, check-ins and AI plan import

**Date:** 3 November 2026. **Owner:** Omar. **Status:** design, waiting for Omar's OK.

This replaces section 2 ("Human coach", P10) of `docs/plan/coach.md` where they differ. It keeps
that plan's engineering (the link document, coach writes only through Cloud Functions, hashed
invites, coached clients get Pro) and changes where the coach works (the phone app, not a web
dashboard first), the prices, and the feature set.

## Why

Two reasons, both real:

1. **The course project (CSEN1114, GUC, Winter 2026).** The project description requires "one
   complete workflow between two distinct user accounts", "meaningful interactions between users",
   Firebase Cloud Messaging with foreground/background handling and tap-to-screen,
   `StreamProvider` for a meaningful live stream, protected routes, an LLM/ML feature on user
   data, and editable profiles with profile images. AGAIN today is a single-user, offline-first
   logger and has none of these. The proposal is due **16 November**; the working app, README,
   technical report and a live demo with two accounts are due **15 December**.
2. **The product.** Personal trainers, many in Egyptian gyms, coach over WhatsApp and PDFs today.
   Hevy Coach, the closest product, is reviewed as weak at check-ins with photos and measurements,
   nutrition, client payments and Arabic. AGAIN already has InBody scanning, progress photos,
   body measurements, a nutrition calculator, week-by-week programs and Arabic with right-to-left
   layout. A coach side turns those into the reason a trainer picks AGAIN.

## Course requirements this covers

| Requirement | Today | After this work |
|---|---|---|
| Multiple users, two-account workflow (J) | none | coach ↔ client link, plans, check-ins, comments, videos, live |
| FCM, foreground/background, tap opens screen (H) | local notifications only | every coach/client event (table in §8) |
| `StreamProvider` live stream (D) | none | coach's client list, client's coach link, comment threads (§9) |
| Protected routes (E) | none | coach and coached screens need sign-in and Back up & sync (§9) |
| Editable profile with profile image (B) | display name only | profile photo, name, contact info (§4) |
| AI on user data (F) | on-device OCR of InBody sheets; MCP server | plus AI PDF → program import (§7) |
| REST API (C) | demo-pack download; Cloud Functions | the AI import function and the coach functions |
| Device capability beyond camera (G) | file selection, video playback | plus QR scanning, video recording |
| Roles (B) | none | not needed (the instructor said roles are optional). A coach is any account that has clients |

The MCP server (`functions/src/mcp`) is presented in the proposal as a second AI feature: an
outside AI reads and writes the lifter's real routines and history.

## Goals

1. **A coach and a client link accounts** with an invite (code, link or QR) and either can end it
   at any time; access stops at once.
2. **The coach sends programs** built in the app's existing program editor, or imported from a PDF
   by AI. They arrive on the client's phone as a folder "From Coach Ahmed", and the client trains
   from them as from any routine.
3. **The coach follows progress live:** workouts as they finish, PRs, body weight, InBody values,
   the photos the client shares, within what the client allows.
4. **Weekly check-ins:** the coach asks (now, or on a repeat such as every Friday) for any of an
   InBody scan, front/side/back photos, weight and a note. The client answers from one screen
   opened by the push.
5. **The coach comments** on a finished workout and on form-check videos; the client replies under
   it (a thread per workout or video, not a general chat).
6. **Form-check videos:** the client records a set (up to 60 s) and sends it; the coach replies.
7. **Nutrition targets:** the coach sets calories and macros; the client sees them on the
   Nutrition screen above their own computed numbers, marked "From Coach Ahmed", read-only. The
   client's own numbers stay as they are (they live in SharedPreferences, `nutrition_profile.dart`).
   Coach targets are a new synced singleton entity `coachTargets` (my call), not part of `meta`, so
   they reach the client without body-data consent.
8. **Paid until:** the coach records "paid until 1 December, via InstaPay" per client; both get a
   reminder before it ends. No payment processing.
9. **Falling-behind list:** the coach's home is the client list, sorted with clients who have gone
   quiet or missed planned workouts first.
10. **Profiles:** both sides have a photo, a name and contact buttons (WhatsApp opens a chat via
    `wa.me`, phone, Instagram).
11. **Push notifications** for every event in §8, opening the right screen when tapped.
12. **A Coach plan** the coach pays for (§10); clients never pay to be coached.

## Non-goals (this version)

- The web dashboard (`againgym.web.app/coach` in `docs/plan/coach.md`). The coach screens are
  built to work on a tablet and a wide window so the web version can reuse them later.
- A general chat. Threads hang off a workout, a check-in or a video; WhatsApp covers the rest.
- Real payments between client and coach.
- More than one active coach per client (my call: simpler rules and UI; revisit if asked).
- Group or team coaching (several coaches under one gym).
- The AI coach chat (section 1 of `docs/plan/coach.md`), which stays a separate project.

## Anti-goals (failure even if it works)

- **A coach sees something the client didn't allow**, or keeps seeing anything after the link ends.
- **A coach write corrupts the client's data or loses a logged set.** The sync engine's
  zero-set-loss bar applies to coach-written routines too.
- **The client app gets heavier for people without a coach.** Nothing coach-related shows until
  the lifter opens Settings › Account › Coach or follows an invite.
- **Storage bills that grow without limit.** Every upload has a size, length and retention limit
  enforced on the server.
- **The demo breaks offline.** The client keeps training with no network; coach features say
  they need a connection instead of spinning.

## Constraints from the project

- Offline-first stays: SQLite is the client's source of truth, Firestore mirrors it
  (`lib/services/cloud/sync_engine.dart`). Coach features read the cloud copy, so a client must be
  signed in with Back up & sync on; the accept screen turns it on with the usual consent.
- Every rule today is `isOwner(userId)` (`firestore.rules`). Coach access is added by rules that
  read the link document; the client's own rules don't change.
- **Coaches never write directly into a client's data.** Programs, comments, check-in requests,
  nutrition targets and paid-until dates go through Cloud Functions that check the link and write
  with the sync contract (`deviceId: 'coach'`, `stamped()`, head `lastWriteAt` bump), exactly as
  `functions/src/mcp/routines.ts` does with `deviceId: 'mcp'`.
- Every user-visible string goes through `tr()` with Arabic in the same change; right-to-left
  layout (`PositionedDirectional`); large text works.
- Providers are wired by hand in `lib/main.dart` (`appProviders()`); new controllers follow that.
- New packages are recorded in `docs/plan/decisions.md` with the reason. Expected:
  `firebase_messaging` (FCM), a QR scanner, a QR renderer, and a video compressor (which ones is
  left to the builder).
- Functions run in `europe-west1`, Firestore in `eur3`, as today.

## 1. Who uses what

- **The coach** uses the same AGAIN phone app with any account. Settings gains **Coaching**; once
  the coach has a client (or opens Coaching), a **Clients** entry appears in the drawer/avatar menu
  that opens the coach home. A coach can also be a lifter and can themselves be coached by someone
  else; a coach can't coach their own account.
- **The client** uses the app as today. Settings › **Coach** shows the linked coach, what they can
  see, and End coaching. A coached client's Home shows a small coach card (next check-in, latest
  comment) and nothing else changes.

## 2. Linking

**Invite.** Coach › Clients › Invite client → a code (`K7Q2-MPX4`), a QR code, and a link
`againgym.web.app/c/K7Q2MPX4` with a WhatsApp share button. Invites are single-use, last 7 days,
and are stored hashed like `mcp_pairings` (`coach_invites/{hash}`).

**Accept.** The client scans the QR (Settings › Account › Coach › Scan code), types the code, or taps the link
(app link opens the screen; without the app, the store). One screen:

> Coach Ahmed (photo, name) will see: workouts and sets, routines, PRs.
> Body weight and InBody: [off]  Photos: only the ones you choose to share
> You can end this at any time.

It needs an account and Back up & sync on; if either is missing, the screen walks through them with
the existing consent. Accept → the `acceptInvite` function checks the coach's client limit (§10),
creates the link, and the coach gets a push "Mona accepted your invite".

**Scopes** (my call): workouts, sets, routines and PRs are always shared while linked; they are
what coaching is. Two things are the client's to control:

- **`body`** (a switch in Settings › Account › Coach; the coach sees whether it is on): body weight,
  measurements and InBody values. Turning it on also turns on the existing body-data cloud consent
  (`consent.bodyDataAt`) if it was off, with one added line saying the coach will see them; without
  that consent nothing reaches Firestore.
- **Photos, one at a time** (Omar, 3 Nov: one place for photos). There is no photo switch. Every
  photo lives in the one **Progress photos** gallery (`progress_photos_screen.dart`), check-in
  photos included, and each photo is either shared with the coach or not. The coach sees only the
  photos the client shared, and the client can unshare any of them there at any time (§6).

**End.** Client: Settings › Account › Coach › End coaching. Coach: client › ⋯ › Remove client. Access stops at
once (rules check the link). The client keeps everything, including the coach's routines, which
become ordinary routines. Every photo goes back to unshared; photos and videos stay the client's; the coach's comments stay
in the client's threads (read-only).

## 3. Sending a program

The coach opens a client › Program › **New program** (the existing program editor,
`program_editor_screen.dart`, with the client's unit), **From my templates**, or **Import a PDF**
(§7). Send → the `sendProgram` function writes the program and routines into the client's data
under the folder "From Coach Ahmed" with `deviceId: 'coach'`. The client gets a push "Coach Ahmed
sent you Push Pull Legs" that opens a preview with **Start this program** / **Not now**; accepting
makes it the active program (as `ProgramInstaller` does for a starter program).

The client may edit or delete those routines; the coach sees that, because it is the client's data.

**A changed version** (my call): every send, first or later, arrives as a pending program the client
previews and accepts; nothing changes in the client's routines until they tap **Use the new
version**. Accepting writes the coach's routines under **new ids** and tombstones the coach's
earlier ones (tombstones stay final, so a routine the client deleted never comes back), and the
client sees "Coach updated Push A". Routines the client made a copy of, or created, are untouched.
Each coach routine carries `coachLinkId` and `coachProgramId` so the function and the app know
which are the coach's. Finished sessions and their sets are never touched; a session in progress
keeps the routine it started from, and the switch applies from the next workout.

**Templates.** The coach can save a program as a template (`coaches/{uid}/templates/{id}`, in the
routine-share JSON format of `lib/services/routine_share.dart`) to send to other clients.

## 4. Profile, photo and contact

A new **Profile** screen (from the avatar/drawer and from Account) edits:

- **Photo**: camera or gallery (`PhotoService`), at most 512 px on its longest side as JPEG, shown
  in a circle (cover), uploaded to `users/{uid}/avatar/{version}.jpg` in Storage; the version sits
  on the public profile document `profiles/{uid}` (plan 1: a document of its own, so a linked
  account can read it without reading the account head, which holds consent).
  Anyone linked to the account (coach or client) may read it.
- **Name** (the existing display name, `AccountName`).
- **Contact**: WhatsApp number, phone, Instagram handle, all optional. Shown only to accounts
  linked by an active link.
- For coaches only: a one-line bio and gym/city, shown on the invite and accept screens.

Profile works for every signed-in account, coach or not (requirement B).

## 5. Live progress (coach side)

**Coach home: Clients.** One row per client: photo, name, workouts this week vs planned (e.g.
2/4), last workout ("Yesterday"), last check-in, paid-until, and a flag. Sorted with flagged clients
first. Flags (my call on thresholds): no workout in 7 days; fewer than half the planned workouts
this week by Friday; a check-in asked and not answered in 3 days; paid-until within 5 days or past.

**Client page** (tabs or sections, adaptive to width):

- **Workouts**: the client's history, newest first, updating live as a workout finishes; open one to
  see every set and comment on it or on one exercise.
- **Progress**: PRs and the lift charts the app already draws (`lift_chart_store.dart`,
  `stats_service.dart`) computed from the client's synced sessions and sets.
- **Body** (scope `body`): body weight and InBody values over time (the synced `measurements`).
- **Check-ins** (§6) and **Videos** (§6).
- **Plan**: the current program, Send program, nutrition targets, paid-until.
- **Contact** buttons.

**How it reads.** The coach's phone reads `users/{client}/…` directly from Firestore with rules that
check the link (§11). The coach's phone keeps no local copy of the client's data beyond Firestore's
cache, and computes the views from those documents with the existing pure stats code where it can.
Live updates come from Firestore listeners on the client's head document (`lastWriteAt`), as the
client's own phones already follow it, then a `changedSince` read.

## 6. Check-ins, comments and videos

**Check-in request.** Coach › client › Ask for a check-in: pick any of InBody scan, photos
(front/side/back), weight, note; send now or repeat (weekday and time, in the client's time zone).
`requestCheckin` writes `users/{client}/checkinRequests/{id}`; a scheduled function creates the
repeats. The client gets a push "Coach Ahmed wants your check-in: InBody and photos" that opens the
**Check-in** screen with only those parts.

**Check-in answer.** One screen, each part in order: InBody (the existing camera + text recognition
flow, `inbody_scan_screen.dart`; values saved as measurements as today), photos (camera with a pose
outline, or picked from the Progress photos gallery), weight, note. Submit writes
`users/{client}/checkins/{id}` (the client's own data, through the normal sync). The coach gets a
push "Mona sent her check-in" that opens it beside the previous one (photos side by side, weight
and InBody changes).

**Photos live in one place** (Omar, 3 Nov). A check-in photo is an ordinary progress photo: it is
saved into the Progress photos gallery (`ProgressPhotoStore`), tagged with the check-in and pose,
and marked shared with the coach because the client sent it. In the gallery, every photo shows a
small "Shared with Coach Ahmed" mark when shared, and the client can:

- share one or several photos with the coach (select, then **Share with coach**), outside any
  check-in; the coach gets one push "Mona shared 3 photos";
- unshare a photo, which removes the coach's access at once;
- see all shared photos with a "Shared" filter.

Sharing uploads only the shared photos (resized to 1600 px JPEG), to the same Storage path the Pro
backup uses (`users/{client}/photos/{id}`), with the photo's Firestore record
(`users/{client}/photos/{id}`) gaining `sharedWithLink`. Sharing works without Pro and without the
photo backup switch; it uploads nothing else. Unsharing deletes the uploaded image and record when
the photo backup is off, or only clears `sharedWithLink` when it is on.

**Comments.** On a workout, an exercise in it, a check-in, or a video. Coach comments go through
`addComment` into `users/{client}/comments/{id}` (synced to the client); client replies are the
client's own writes. Each comment pushes the other side and opens that thread.

**Form-check videos.** Client: from a set in a workout (live or finished) › Record form check, or
from the gallery. Limits: 60 s, compressed on the phone to 720p (about 6 MB), rejected above 25 MB.
Uploaded to `users/{client}/videos/{id}.mp4` with a record in `users/{client}/videos/{id}` (exercise,
set, note). The coach gets a push and replies in the video's thread. **Retention:** a video is
deleted 30 days after the coach first opened it, unless the coach pins it (up to 10 pinned per
client); a scheduled function does the deletion. The client is told this when sending.

## 7. AI: import a coach's PDF

**Flow.** Coach › client › Program › Import a PDF (or Coach › Templates › Import), choose a file
(`file_selector`, PDF up to 20 pages and 15 MB). The app sends it to the `importPlan` function,
which checks the coach's monthly import allowance (§10), asks the model to return the plan in
the routine-share JSON format (with the exercise names the library knows, as
`lib/services/ai_routine_prompt.dart` already lists them), validates it with the same decoder
(`SharedRoutine.decodeAll`), and returns it. The app opens it in the program editor as a draft the
coach checks: names the importer matched, names it didn't (added as the coach's own exercises, as
the share import does today), sets, reps, rest, weeks. Nothing reaches a client until the coach
taps Send. Arabic and scanned PDFs are expected.

**Provider.** Behind one interface on the server (`PlanReader.read(pdf) → SharedRoutine JSON`).
Starting choice: **Gemini 3.8 Flash** (about $0.06 per 10-page import, estimated), called from the
function. The provider is picked after a test on 3–5 real coach PDFs, including an Arabic and a
scanned one, against Claude (Haiku 5.5, Sonnet 5.5, Opus 5.5); switching is a server change only.
Calling the model from the function rather than from the app with Firebase AI Logic is my call:
the allowance has to be counted on the server anyway, the key never ships, and the provider can
change without an app release.

**Failure.** No connection, allowance used up, a PDF that isn't a plan, or a model answer that
doesn't decode: one clear line and nothing half-imported. An import that fails doesn't count
against the allowance.

## 8. Notifications

`firebase_messaging` on both sides. A device registers its token in `users/{uid}/devices/{id}`
(the existing registry) when the account is a coach or is coached. Functions send; the app handles
foreground (an in-app banner), background and terminated (system notification), and a tap opens the
screen in the table. Tapping while signed out, or into an ended link, opens Settings › Account › Coach with a
short explanation instead.

| Event | To | Opens |
|---|---|---|
| Invite accepted | coach | the client's page |
| Program sent or updated | client | program preview |
| Check-in requested (and each repeat) | client | Check-in screen, with the asked parts |
| Check-in reminder (not answered in 2 days) | client | Check-in screen |
| Check-in submitted | coach | that check-in |
| Workout finished | coach (off by default per client, a switch on the client page) | that workout |
| New PR | coach (off by default per client, Omar 3 Nov; a switch beside the one above) | that workout |
| Photos shared outside a check-in | coach | those photos |
| Comment or reply | the other side | that thread |
| Form video sent | coach | that video |
| Nutrition targets changed | client | Nutrition screen |
| Paid-until in 5 days, and on the day | both | the client's Plan section / Settings › Account › Coach |
| Link ended | the other side | Clients / Settings › Account › Coach |

Payloads carry only ids (`type`, `linkId`, `targetId`), never workout or body data.

## 9. State, live streams and protected routes

- **`StreamProvider`s** (requirement D), added in `appProviders()`:
  - `StreamProvider<CoachLinkState>` for the signed-in account's own coach link (client side): the
    Home card and Settings › Account › Coach rebuild when the coach sends something or the link ends.
  - `StreamProvider<List<ClientSummary>>` for the coach's client list: live from `coachLinks` where
    `coachUid == me` plus each client's head document.
  - Comment threads are streams scoped to their screen (`StreamProvider` above the thread widget).
- **`ChangeNotifier`s**: `CoachController` (invites, send program, import, requests, targets,
  paid-until; calls the functions; `busy` / `error` like `AccountController`) and
  `ClientCoachController` (accept, scopes, end, check-in drafts).
- **Drafts** in local storage: a check-in in progress and an imported program being checked
  survive the app being closed (Hive, as `builder_draft_store.dart` does).
- **Protected routes** (requirement E): new named routes in `AppRoutes` (`/coach/clients`,
  `/coach/client`, `/coach/checkin`, `/coach/video`, `/coach/thread`, `/checkin`, `/profile`,
  `/coach/accept`) go through one guard: no account → the sign-in screen, then on to the route;
  Back up & sync off → its consent; no active link for a client route → Clients with a short line.
  Notification taps and the invite link use the same named routes with arguments.

## 10. The Coach plan

A separate subscription from Pro, sold in the app through RevenueCat as a second entitlement
(`coach`), with products per tier. **Clients of a paid coach (Coach and up) get Pro while coached**
as a RevenueCat promotional entitlement, removed when the link ends or the coach drops to Starter
(Omar, 3 Nov). Clients of a Starter coach get everything coaching needs (the coach's programs,
check-ins, photo sharing, comments, form videos) but not the rest of Pro, so two free
accounts can't "coach" each other into Pro.

| Plan | Active clients | Egypt | Elsewhere | Form-video storage | AI imports / month |
|---|---|---|---|---|---|
| Starter | 2 | free | free | 1 GB | 3 |
| Coach | 15 | EGP 499/mo | $14.99/mo | 10 GB | 30 |
| Pro Coach | 50 | EGP 999/mo | $34.99/mo | 40 GB | 100 |
| Elite | 150 | EGP 1,999/mo | $69.99/mo | 120 GB | 300 |
| Extra clients | +50 each, Elite only | EGP 499/mo | $14.99/mo | +40 GB | +100 |

Egypt prices are Omar's (Coach, Pro Coach); Elite, the extra block and prices outside Egypt are my
proposal. Limits are enforced by the functions (`acceptInvite` refuses past the client limit with
"Coach Ahmed's plan is full"; `importPlan` counts imports; uploads past the video quota are
refused by a function-maintained usage counter checked in Storage rules). A coach who drops to a
smaller plan keeps their clients but can't accept new ones until under the limit.

**What it costs us** (estimates, third-party pricing pages, to confirm on the official ones):
under $0.05 per coached client per month for Firestore, photos, videos and FCM, plus about $0.06 per
AI import on Gemini Flash. The store's 15% is the largest cost.

## 11. Data and rules

```
coachLinks/{coachUid}_{clientUid}
  coachUid, clientUid, status: active|ended, scopes {body},
  createdAt, endedAt, paidUntil?, paidNote?, notifyWorkouts, notifyPRs (both default false)
coach_invites/{sha256(code)}          coachUid, expiresAt, usedAt   (Admin SDK only)
coaches/{coachUid}                    plan, clientLimit, usage {imports, videoBytes, month}
coaches/{coachUid}/templates/{id}     routine-share JSON
profiles/{uid}                        name, photoVersion?, whatsapp?, phone?, instagram?, bio?, gym?
coach_access/{uid}                    exists = coach features on for this account (Admin SDK only)
users/{client}/checkinRequests/{id}   parts, dueAt, repeat?, from coach (via function)
users/{client}/checkins/{id}          requestId?, weight?, note?, photoIds[], measurementIds[]
users/{client}/photos/{id}            existing record, plus sharedWithLink?, checkinId?, pose?
users/{client}/comments/{id}          target {kind, id, exerciseId?}, authorUid, text, createdAt
users/{client}/videos/{id}            exerciseId, setId?, note?, bytes, seenAt?, pinned
users/{client}/coachTargets/current  kcal, protein, carbs, fat, note, coachUid (via function)
Storage: users/{uid}/avatar/…, users/{client}/photos/{id} (existing), users/{client}/videos/{id}.mp4
```

New synced collections (`checkins`, `checkinRequests`, `comments`, `videos`, `coachTargets`) join
`syncedCollection` and `sync_schema.dart` with the usual stamped contract.

**Rules** (Firestore and Storage, cross-service `firestore.get` in Storage):

- A coach may **read** `users/{client}/sessions`, `sets`, `routines`, `programs`, `exercises`,
  `goals`, `checkins`, `checkinRequests`, `comments`, `videos`, `coachTargets` and the head document when
  `coachLinks/{coach}_{client}` has `status == 'active'`; `measurements` only with `scopes.body`;
  a photo record and its image only when the record's `sharedWithLink` is that link;
  never `devices` or `consent`.
- A coach may never **write** under `users/{client}`; functions do.
- Profiles and avatars are readable by the owner and by the other side of an active link.
- A client may change their link's `scopes` and set `status` to `ended`; nothing else on the link.
- Rules tests (`tool/firestore_rules_test`): a stranger, a coach with no link, with an ended link,
  with `body` off, and a photo never shared or since unshared can't be read; a coach can't write; a client can't widen anything but
  their own scopes; Storage sizes and types are enforced.

## 12. Cloud Functions

`createInvite`, `acceptInvite`, `endLink`, `sendProgram`, `saveTemplate`, `importPlan`,
`requestCheckin`, `addComment`, `setNutritionTargets`, `setPaidUntil`, `pinVideo`; Firestore
triggers that push on check-in submitted, client reply, video sent, workout finished/PR; scheduled
jobs for check-in repeats and reminders, paid-until reminders, video retention, and monthly usage
reset. The app-facing ones are one REST API (`coach` HTTP function at `againgym.web.app/api/coach/…`,
JSON, `Authorization: Bearer <Firebase ID token>`, the same pattern as the MCP pairing call, so no
new client package), in `europe-west1`,
checking the link and the coach entitlement (`revenueCatPro(uid, 'coach')`, which already takes the
entitlement), with tests beside the MCP ones. `deleteUserData` also ends the account's links and
deletes its invites, templates and avatar.

## 13. Long-term: Firebase and media

Firebase stays: the client's reads are tiny because SQLite is the source of truth, and FCM, Auth
and rules fit this well. The one cost that grows is video downloads (about $0.12/GB). Videos and
shared photos go through a storage interface like `PhotoStorage`, so they can move to Cloudflare
R2 (no download fees) by changing one class on the app and one on the server, when the media bill
passes about $100 a month. Not before launch.

## 14. Release and order of work

**Demo first, behind a switch** (Omar, 3 Nov). Everything coach-related is hidden unless the Remote
Config flag `coach_enabled` is on (the fleet switch; the app already reads Remote Config in
`AppUpdateCheck`) **and** the account has a `coach_access/{uid}` document, written by hand in the
console for the demo and beta accounts (plan 1: the app has no Analytics, so a Remote Config user
property isn't available). It is on for
the demo accounts and off for store users until a closed beta with real trainers. Functions and
rules deploy to the production project but refuse coach calls from accounts without the flag.
Store builds such as 1.0.1 are unaffected.

**Clients need no flag** (Omar, 17 Nov: testers couldn't accept his invite). With the fleet switch
on, any signed-in account sees the client's side: accepting an invite, My coach, programs and
check-ins sent to it (`CoachGate.enabled`). The `coach_access/{uid}` document now only decides who
coaches: Clients, inviting, sending programs, a coach's bio and gym (`CoachGate.canCoach`,
`RouteNeed.coaching`). The server already worked this way: preview, accept, end and accepting a
program were open to any signed-in account.

**Coaches need no flag either** (Omar, 20 Nov, for testing). Any signed-in account can coach too:
`CoachGate.canCoach` equals `enabled`, and `coach_access/{uid}` is no longer read by the app or
the server (`requireCoach` is gone). Each coach route still checks that the caller is that link's
coach (`notYourLink`, `notLinked`), templates stay the caller's own, and invites and imports keep
their per-coach caps. `canCoach` and `RouteNeed.coaching` stay separate so a coach-only gate can
return in one place.

**Cut line for 15 December: steps 1–9.** Step 10 (selling the Coach plan) comes after the demo;
until then every coach is treated as Starter's limits raised to Pro Coach's, and clients don't get
promotional Pro.

Ordered so the demo's spine lands first if time runs short:

1. Profile, photo and contact.
2. Linking: invites, QR, accept, scopes, end; rules and rules tests; `StreamProvider`s; route guard.
3. Send program (editor and templates) into the client's folder.
4. Coach home and client page: live workouts, progress, body.
5. FCM: registration, foreground/background, tap routing; events so far.
6. Check-ins: requests, repeats, answer screen, side-by-side review.
7. AI PDF import.
8. Comments and form-check videos with retention.
9. Nutrition targets, paid-until, falling-behind flags.
10. Coach plan in RevenueCat, promotional Pro, limits (after the demo).

Course deliverables alongside: the proposal (16 Nov) uses this document; README setup without
secrets; the technical report (architecture, data model, functions, AI); a demo script on two
phones with two seeded accounts.

## 15. Testing

- Unit tests for the controllers with the existing fakes (`fake_auth_service.dart`,
  `fake_sync_remote.dart`, which enforces rules in memory), extended for a second account.
- Rules tests for every case in §11 on the emulator.
- Function tests for link checks, limits, the sync contract of coach writes, and `importPlan`'s
  validation (with a recorded model answer, no live calls in tests).
- Sync convergence tests: a coach-written routine while the client edits the same routine offline;
  no set is ever lost.
- An integration test of the two-account flow (invite → accept → send → train → check-in →
  comment) for the demo.
- Widgets in English and Arabic, large text, phone and tablet widths.

## Changed in plan 3

Where building the notifications (plan 3) settled something this spec left open or got wrong:

- §8 "registers its token in `users/{uid}/devices/{id}`": that registry is replaced whole daily and
  its rule needs `lastSeenAt == request.time`, so tokens live in their own owner-only
  `users/{uid}/pushTokens/{installId}` (still never readable by a coach, §11).
- §8 "when the account is a coach or is coached": a coach without clients must hear the first
  accept, so registration follows `CoachGate` instead.
- §8/§12 "triggers that push on … workout finished/PR": the server can't know a PR without the
  client's history and the app's rules, so the client's phone writes `coachEvents/{sessionId}` with
  its PR count, and the trigger is on that document.
- §8 "Tapping … into an ended link opens Settings › Account › Coach": right for the client; the
  coach side lands on Clients (plan 2's `ClientLinkGate`), the coach's own coaching home.
- §8 "Payloads carry only ids": the data does (`{type, linkId, targetId}`), but the notification
  text carries names and the program name, as §3's own example; no workout content.
- §9's route list has no coach workout route; `/coach/workout` is added for workout and PR taps.
- §11's `coachLinks` doesn't say who ended a link; `endedBy` is added so the right side is told.
- The spec never says where the recipient's language is known on the server: the token document's `lang`.
- §14 hides Coach without the switch; an invite link tapped on such an account says invites aren't
  open for it rather than doing nothing.

## Changed in plan 4

Where building check-ins, shared photos and the PDF import (plan 4) settled something this spec left
open or got wrong:

- §7 / "Decided later" provider: the app has no model call to reuse (Plan with AI is copy-paste;
  MCP is inbound); `importPlan` calls Gemini Flash over REST with a secret key, behind `PlanReader`,
  the model id a parameter; the PDF test picks the final one.
- §7 "PDF up to … 15 MB": 14 MB, to fit Gemini's 20 MB inline request; 20 pages counted with `pdf-lib`.
- §7/§12 `importPlan` in the `coach` function: its own `coachImport` function (memory, time, the key);
  a 50 s model deadline under Hosting's 60 s rewrite limit.
- §7 "validates it with the same decoder (`SharedRoutine.decodeAll`)": the server validates with
  `parseProgram`, the send route's twin of the decoder; the app decodes with `SharedRoutine.fromJson`.
- "Left to the builder" prompt: a TypeScript twin of `AiRoutinePrompt`'s format rules, kept equal by a
  Dart test.
- The import prompt reuses `formatRules` verbatim, in the lifter's voice ("your routine"), each prompt
  stating its own container, rather than a coach-worded copy that could drift (Ruling R11).
- §12 "monthly usage reset": a month key in `coaches/{uid}.usage`, no job.
- §11 `checkinRequests` as a synced collection: function-written and read live instead; `checkins` is
  synced (v9).
- §11 `checkins` fields: plus `linkId` (coach reads his link's only), `submittedAt`, `weightKg`,
  `inbody`; sending body values needs the body-data cloud consent.
- §6 repeats "in the client's time zone": `profiles/{uid}.tz`; one repeat per link, on the link;
  a due time 12 h past is skipped.
- §6 repeats for a client without a profile name (so no profile, no zone): the coach's zone is used,
  and the coach's sheet labels the time "your time" rather than the client's (Ruling R8).
- §8 reminder and "photos shared" rows belong to §6's features and ship here; photos shared reaches
  the server as a phone-written `coachEvents` doc.
- §8 a tapped push that cold-starts the app: the tap is held until `CoachGate` is on and the client's
  `MyCoach` has loaded, so it doesn't land on a false "coaching ended" (Ruling R9).
- §2 "Every photo goes back to unshared" on end: done by the link trigger on the server (link ids
  repeat on a re-link) and by the phone for its own marks. The trigger unshares every photo of the
  ended link unconditionally, even on a retried run after the same link is made again (it logs a
  warning), since no bound is safe without a phone-written share time (Ruling R3).
- §6 sharing "works … without the photo backup switch": backup's purge keeps shared photos.
- §10 "Clients of a Starter coach get everything coaching needs": InBody scanning in a check-in skips
  the Pro gate.
- §6 "camera with a pose outline": the outline shows before the system camera opens.
- §6 "Mona sent her check-in": the copy says "their" (no gender is known).
- §9 drafts "(Hive, as `builder_draft_store.dart` does)": that store is SharedPreferences, and so are
  these drafts.
- §11 rules "a photo record … only when the record's `sharedWithLink` is that link": also, only the
  server and the sharing code ever write that field, and a link's end is retried until every photo is
  unshared.
- §2 body scope vs check-ins: a check-in carries the weight and InBody values the client sent (readable
  without `scopes.body`); withdrawing the body-data consent clears them.
- §2 body scope off: a check-in's weight and InBody still reach the coach, because the client sends
  them one check-in at a time, and the Check-in screen says so (Ruling R4(b)).
- §7 "Coach › Templates › Import": the editor's Save as template after an import; no Templates screen
  exists.

## Left to the builder

- Which QR, QR-render and video-compression packages (recorded in `decisions.md`).
- Exact screen layouts within the app's existing design (glass sheets, `AdaptiveScaffold` widths).
- How the coach's views compute stats from Firestore documents (reuse the pure stats code where
  possible).
- The prompt for `importPlan`, built from `ai_routine_prompt.dart`.

## Decided later

- **The AI provider** for `importPlan`, after the PDF test.
- Prices outside Egypt and the Elite tier, before sales open.
- Whether clients can have more than one coach.
