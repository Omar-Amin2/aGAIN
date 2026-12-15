# Cheat sheet: coach–client

## Say this if asked "how does it work?"

"Each user has their own data in Firestore. A **link document** says who coaches whom. The coach can
**read** the client's data while the link is active, and every **change** goes through our API, which
is a Cloud Function that checks it. Triggers then send the push notification."

```
 Coach (iPad)                                              Client (iPhone)
     |  invite, send program, ask check-in                      |  accept, start program
     +----------> HTTPS POST + Firebase ID token <--------------+
                                |
                     Cloud Function "coach"  (REST API)
                                |  checks, then writes
                                v
   Firestore:  coachLinks/{coach}_{client}   users/{client}/...   ^
                                |                                 | workouts: SQLite first,
                     trigger -> FCM push to the other phone       | then sync (about 2 s after a set)
                                                                  |
     coach reads users/{client}/... live, if the rules allow it --+
```

## How an API call works

1. The app's `CoachApi._post()` gets the **Firebase ID token** (proof of who is signed in).
2. It sends an **HTTPS POST** with JSON and `Authorization: Bearer <token>`. It waits 15 seconds.
3. Firebase Hosting forwards `/api/coach/**` to the function.
4. The function **verifies the token** (no valid token: 401), matches the path, checks, writes.
5. It answers with JSON, or a status and an error code. The app turns the code into a message.

| Action | Path (all POST) |
|---|---|
| Make an invite | `/api/coach/invites` |
| See who the code belongs to | `/api/coach/invites/preview` |
| Accept | `/api/coach/links/accept` |
| End the link | `/api/coach/links/{id}/end` |
| Send a program | `/api/coach/clients/{uid}/programs` |
| Client starts it | `/api/coach/programs/{id}/accept` |
| Ask for a check-in | `/api/coach/clients/{uid}/checkins` |
| Read a PDF | `/api/coach/import` (its own function, calls Gemini) |

Files: `lib/services/cloud/coach_api.dart` (app), `functions/src/coach/server.ts` (server).

## How it is linked to Firebase

| Service | What we use it for |
|---|---|
| **Auth** | Who the user is. The token goes with every API call |
| **Firestore** | Links, programs, check-ins, synced workouts. Live updates with `snapshots()` |
| **Security rules** | Decide who can read what, on the server |
| **Cloud Functions** | The API, the triggers, a schedule every 15 minutes for weekly check-ins |
| **Cloud Messaging** | Push. Each phone saves its token in `users/{uid}/pushTokens` |
| **Storage** | Profile photos and shared progress photos |

## The coach–client link

- The code is **8 characters**, lasts **7 days**, works **once**. Only its **hash** is stored.
- Accept runs in one **transaction**: code valid and unused, not your own code, you have no other
  coach, the coach is under **50 clients**. So two people can't use one code.
- The link is `coachLinks/{coach}_{client}` with `status`, `scopes.body` and timestamps.
- Ending it sets `status: ended`. Rules check the status on **every** read, so access stops at once.
- The coach **never writes** the client's data. The client decides whether body data is shared.

## The code pattern (same for every action)

`Screen → Controller → CoachApi → Cloud Function → Firestore → Stream → Screen`

- **Controller**: a `ChangeNotifier` with `busy` and `error`. Buttons are disabled while busy.
- **StreamProvider**: listens to Firestore, so screens update by themselves. `null` = loading
  (spinner), empty list = empty state, otherwise the list.
- `context.watch` rebuilds on change. `context.read` only calls.
- **Offline**: logging works (SQLite first). Coach actions need a connection and say so.

## UI and widgets

| You used | Where | Why |
|---|---|---|
| `GlassScaffold` | Coach pages | Same page frame everywhere |
| `GlassPanel` (our own card, frosted with `BackdropFilter`) | Client cards, sections | One look for every card |
| `PrimaryButton` | Accept, Send | One main action per screen |
| `ListView`, `Column`, `Row`, `Expanded` | All screens | Scrolling lists and layout |
| `DefaultTabController` + `TabBarView` | A client's page | Swipe between tabs. The tab pills are our own widget |
| Bottom sheets (`showGlassSheet`) | Invite, send program, ask check-in | A short task without leaving the screen |
| Dialog | Before removing or ending | Confirm a destructive action |
| `SnackBar` | After accept, send | Feedback |
| `CircularProgressIndicator` | While loading | Loading state |
| `SwitchListTile.adaptive` | Sharing and repeat switches | Looks native on iOS and Android |
| `QrImageView` / `MobileScanner` | Invite / scan | Show and read the QR code |
| `ConstrainedBox` (720 wide) | Clients list | Doesn't stretch on a tablet |
| `StreamBuilder`, `FutureBuilder` | A few local cases | Data only one widget needs |

Words to use: **responsive** (adapts to size), **adaptive** (native look per platform),
**loading / empty / error states**, **feedback**, **confirmation**, **consistency**,
**privacy by default** (body sharing starts off).

## Likely questions

1. **Why Cloud Functions and not writing from the app?** The app can't be trusted. The server checks
   several conditions and writes in one transaction.
2. **How does the coach see the workout?** The phone syncs it to Firestore. The coach's app listens
   for the client's newest change and loads it. The rules allow it because the link is active.
3. **How does the notification arrive?** A Firestore trigger sees the new document and sends an FCM
   push to the tokens of the other account. It carries ids only, no workout or body data.
4. **Is it REST?** It is an HTTP JSON API with paths per resource and Bearer tokens. We use POST for
   every action.
5. **Provider or StreamProvider?** Provider gives an object or value to the widgets below it.
   StreamProvider also listens to a stream and rebuilds on each new event.
6. **What would you improve?** One coach per client, no chat, no web dashboard for coaches.

**If you don't know:** say what you do know and name the file. "That check is on the server, in
`links.ts`." Don't guess.

## Your hour before

| Minutes | Do |
|---|---|
| 0–10 | Say the first paragraph and draw the diagram from memory |
| 10–25 | "How an API call works" and "The link" |
| 25–40 | Likely questions, out loud |
| 40–50 | UI table: point at each widget on the running app |
| 50–60 | Run your demo part once, then **End coaching** |
