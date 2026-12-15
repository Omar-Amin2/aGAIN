# Study guide: the coach–client flow

Read this with the files open. Words marked **(L4)**, **(L6)** and so on are from that lecture.

## Tomorrow night, about 4 hours

| Time | What |
|---|---|
| 0:00–0:40 | Set up the two phones (checklist in `demo-script.md`). Do this first: it is where surprises are |
| 0:40–1:40 | Parts 1–3 below, opening each file once |
| 1:40–2:10 | UI/UX words and likely questions. Say the answers out loud |
| 2:10–3:30 | Rehearse the demo twice, then once with the pitch |
| 3:30–4:00 | Screen-record a clean run, remove the test link, charge both phones |

## 1. The whole thing in five lines

1. There are two accounts. A **link document** `coachLinks/{coach}_{client}` says who coaches whom.
2. The **client's phone** saves workouts in SQLite first, then a sync engine copies them to Firestore.
3. The **coach's phone** reads the client's Firestore data live. Security rules allow it only while the link is active.
4. The coach **never writes** the client's data. They call a **Cloud Function** (our REST API), which checks and writes.
5. A **Firestore trigger** sees the write and sends a push with FCM.

Say that and you have answered most of the questions.

## 2. Follow one action: the client taps Accept

| Step | Where | What happens |
|---|---|---|
| Button | `lib/screens/coach/accept_coach_screen.dart:73` `_accept()` | Calls the controller, then shows a SnackBar |
| Controller | `lib/state/client_coach_controller.dart:191` `accept()` | A `ChangeNotifier` **(L6)**. Turns body-data consent on if asked, calls the API, undoes the consent if it fails |
| REST call | `lib/services/cloud/coach_api.dart:372` `_post()` | HTTP POST **(L6)** with `Authorization: Bearer <Firebase ID token>` **(L7)** |
| Server routing | `functions/src/coach/server.ts:80` `route()` | Checks the token, then matches `/api/coach/links/accept` |
| Logic | `functions/src/coach/links.ts:63` `acceptInvite()` | One **transaction**: code valid and unused, not your own code, client has no other coach, coach not full. Marks the code used and creates the link |
| Push | `functions/src/index.ts:324` `coachLinkPush` | Trigger on the link; tells the coach |
| Screen updates | `lib/main.dart:648` and `:684` | Two `StreamProvider`s are listening to the links, so both phones redraw by themselves |

**Why a transaction?** Two people scanning the same code at once can't both get in.

## 3. The four pieces you should be able to explain

**State: Provider (L6).** Two kinds here.
- `ChangeNotifier` for actions: `CoachController` (coach) and `ClientCoachController` (client). Each has
  `busy` and `error`, and calls `notifyListeners()`. The screen disables the button while busy.
- `StreamProvider` for live data: `StreamProvider<List<ClientSummary>?>` is the coach's client list.
  It starts as `null` (spinner), then `[]` (empty state), then the list. The stream is
  `myClientsStream` in `lib/state/coach_streams.dart:223`, built on Firestore `snapshots()` **(L8)**
  in `lib/services/cloud/coach_links.dart:60`.
- `context.watch` rebuilds on change; `context.read` only reads **(L6: `listen: false`)**.

**Navigation and protected routes (L5).** Named routes with `pushNamed` and arguments, in
`lib/app_routes.dart`. `guarded()` (line 249) wraps coach screens in a `RouteGuard`
(`lib/widgets/route_guard.dart`), which checks in order: signed in, Back up & sync on, coach feature
switched on. If one is missing you see a screen that says how to fix it.

**Security (L8).** `firestore.rules`: `activeLink()` (line 229) and `coachOf()` (line 310). A coach
can read a client's sessions, sets, routines, programs, exercises and goals while the link is active;
body measurements only if the client's switch is on; a photo only if it was shared. The check is on
the server, so changing the app cannot get around it.

**Local first (L3, L5).** SQLite is the source of truth on the phone **(L3)**; drafts and settings use
SharedPreferences **(L6)**. A logged set is pushed to the cloud 2 seconds later
(`lib/state/sync_controller.dart:215`). Offline, it waits and goes up when the network returns.

**Notifications (L8).** In `lib/services/push/push_messaging.dart`:
- app open: `onMessage`, we show a banner with **Open**;
- app in background, notification tapped: `onMessageOpenedApp`;
- app closed, opened by the tap: `getInitialMessage`.

The push carries only ids (type, link, target), never workout or body data. Each phone's token is
saved in Firestore so the function knows where to send.

**The other steps, same pattern** (screen → controller → REST → function → trigger → stream):
send a program is `sendProgram` (`coach_api.dart:260`); the program waits as *pending* until the
client accepts it. A check-in request is written by the function; the client's answer is their own
synced document.

## UI/UX words, with where to point

| Word | Meaning | In your flow |
|---|---|---|
| **Responsive (L4)** | Layout changes with screen size or orientation | Coach pages have a maximum width (720 for Clients, 960 for a client page), so they don't stretch on a tablet |
| **Adaptive (L4)** | Looks native on each platform | iOS gets Cupertino icons and buttons, Android Material: `lib/widgets/adaptive.dart`, `SwitchListTile.adaptive` |
| **Breakpoint (L4)** | Width where the layout changes | Compact under 600, medium 600–839, expanded 840+ (`lib/theme/layout.dart`) |
| **MediaQuery / LayoutBuilder (L4)** | Ask for screen size / parent's constraints | The invite QR shrinks when the text size is large |
| Loading state | Something is happening | Spinner before the client list arrives |
| Empty state | Nothing yet, and what to do | "Invite your first client" |
| Error state | What failed and a way back | "Offline: showing what loaded before." with **Try again** |
| Feedback | The app answers every action | SnackBar "You're now coached by …", buttons disabled while busy |
| Input validation | Stop bad input early | Invite code is formatted XXXX-XXXX; a weight must be above 0 |
| Confirmation dialog | Ask before something destructive | Remove client, End coaching |
| Consistency | Same things look and behave the same | Same cards, buttons and sheets as the rest of the app |
| Privacy by default | Sharing is off until chosen | The body-data switch starts off and says what it shares |
| Progressive disclosure | Show things only when needed | The Clients tab appears only once you have a client |
| Accessibility and localisation | Usable by more people | Screen-reader labels, large text, Arabic right-to-left |

The first five (L4) are the words the lectures actually use. The rest are standard UX terms that
match the project's "loading/empty/error states" and "appropriate feedback" line.

## Likely questions

1. **What is the difference between Provider and StreamProvider?** Provider holds a value or object and
   the app tells it when it changes; StreamProvider listens to a stream and rebuilds on each new event.
2. **The lecture used StreamBuilder. Why StreamProvider?** Same idea, but the stream is created once at
   the top of the app and any screen can read it; the project description asks for it.
3. **Why Cloud Functions instead of writing from the app?** Rules can't safely express "one coach per
   client, unused code, coach not full" plus the writes together. The server can, in one transaction.
4. **Can a coach see my data after I end it?** No. The rules read the link's status on every request.
   What the coach's phone already loaded on screen is closed, and the client keeps everything.
5. **What happens offline?** Logging works. Coach actions need a connection and say so.
6. **Where is the AI in your part?** Importing a coach's PDF plan: the function sends it to Gemini and
   returns days, exercises and sets that the coach checks before anything is sent.
7. **Where is it weak?** One coach per client, no chat or comments yet, no web dashboard.
8. **Did you use AI tools?** The course allows it, but you must defend the code. Answer honestly, and
   use this guide so you can.
