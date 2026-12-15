# AGAIN: Technical Report

**CSEN1114 Mobile Application Development, Winter 2026 · Project deliverable (due 15 December)**
**Team:** Omar Ahmed Fawzy, Abdelrahman Nagi, George Amgad, Abdullah Essam, Mohamed Sherif

AGAIN is a Flutter workout tracker for iOS and Android. A lifter logs workouts offline on the phone. An optional account backs the data up to Firebase. A lifter can also link to a personal trainer who sees their progress, sends programs and asks for check-ins. This report covers the architecture, the data model, the API integrations, the AI features and the main design decisions. Section 8 lists where to find each claim in the repository.

---

## 1. Idea and value

- **Problem.** Logging sets is slow and most apps lock basics behind a subscription. AGAIN keeps the phone as the source of truth, so logging works with no network and no account.
- **Users.** Lifters (free) and personal trainers (coaches), who use the same app with a coaching switch turned on.
- **Monetisation.** A Pro tier sold through RevenueCat (`purchases_flutter`), with a 14-day Pro preview per account. Without a RevenueCat key the build uses a test store that charges nothing. Pro sales are switchable (`PRO_SALES`), so a build can ship selling nothing.
- **Multi-user workflow.** The coach and client workflow in section 5.

## 2. Architecture

```
                 ┌────────────────────── Flutter app ──────────────────────┐
  Screens  ───►  │ Provider: ChangeNotifier controllers + StreamProviders   │
 (lib/screens)   │ Services: sync engine, coach/form-check API clients, FCM │
                 └──────┬───────────────┬───────────────┬───────────────────┘
                        │               │               │
                SQLite (sqflite)   Hive + SharedPrefs   Firebase: Auth, Firestore,
                source of truth    settings, drafts,    Storage, Messaging, Remote Config
                schema v9          favourites, photos          │
                                                               ▼
                                  Cloud Functions (europe-west1, Node/TypeScript):
                                  /api/coach/**  /api/coach/import  /api/form/check
                                  /mcp  + Firestore triggers → FCM pushes
                                                               │
                                                  Gemini API (AI), Firestore (Admin SDK)
```

**State management.** `lib/main.dart` builds the provider tree (`appProviders`). Controllers extend `ChangeNotifier` (account, settings, active workout, stores). Four `StreamProvider`s carry the live coaching data: `MyCoach`, the pending programs list, the pending check-ins list and the client summaries list (`main.dart`, `lib/state/coach_streams.dart`). After a stream fails or closes, it listens again after a doubling delay (2 s up to 5 min, `lib/state/backoff.dart`).

**Navigation.** Named routes are declared in `lib/app_routes.dart`, with arguments passed as a `Map` and documented in a table. Protected routes go through `RouteGuard` (`lib/widgets/route_guard.dart`), whose requirements are `signedIn`, `backupOn`, `coach` and `coaching`. A deep link or a stale tap on a guarded route lands on a screen that says what is missing, instead of an error.

**Responsive layout.** `lib/theme/layout.dart` defines Material window size classes (compact under 600 dp, medium 600–839, expanded 840 and up). Phones get a bottom tab bar and tablets a side rail. Form screens share one 480 dp column (`kFormMaxWidth`), and the workout dock caps at 640 dp. Phones stay in portrait, while tablets may rotate (`OrientationPolicy`).

## 3. Data model

**On the phone (SQLite, schema version 9, `lib/db/schema.dart`).** Tables: `exercises`, `exercise_aliases`, `programs`, `routines`, `routine_exercises`, `workout_sessions`, `set_entries`, `goals`, `user_profile`, `body_measurements`, `checkins`, `import_batches`, plus the sync bookkeeping tables `sync_state`, `sync_outbox`, `sync_tombstones`, `sync_cursors` and `sync_parked`. Each table declares the schema version that added it, and migrations are generated from those declarations. Records use UUID keys, so merging two phones' data never duplicates a record.

**In the cloud (Cloud Firestore, `firestore.rules`).**

| Path | Holds | Who may access |
|---|---|---|
| `users/{uid}` | Account head: display name, backup consent, Pro-preview start | Owner only, with typed field validation |
| `users/{uid}/{collection}/{id}` | The synced copy of the phone's data | Owner; a linked coach may read only the collections the rules mark coach-readable |
| `users/{uid}/devices/{id}` | The account's phones (model, platform, last seen) | Owner |
| `users/{uid}/coachPrograms`, `checkinRequests`, `coachEvents`, `pushTokens` | Coaching inbox items and FCM tokens | Owner reads. Functions write programs and check-in requests; the client's phone creates `coachEvents` (a finished workout) and registers its own push token |
| `coachLinks/{coachUid}_{clientUid}` | Who coaches whom, and which data the client shares | Either party reads; the client may change sharing or end the link; creation is by a function only |
| `profiles/{uid}` | What a linked account may see of this one | Owner writes; owner and linked side read |
| `coaches/{uid}/templates/{id}` | A coach's program templates | Owner reads; written by the functions only |
| `coach_access/{uid}` | Server-set coaching entitlement | Owner `get` only; no writes |

Rules deny by default. The sync engine resolves conflicts by last writer, and the `lastWriteAt` stamp must be the server's clock, so a phone with a wrong clock cannot win every conflict. A tolerance of one day is allowed for client-written times. Rules are tested against the Firestore emulator (`tool/firestore_rules_test`).

**Firebase Storage** (`storage.rules`) holds progress photos (`users/{uid}/photos/…`) and avatars (`users/{uid}/avatar/…`).

**Local persistence beyond SQLite.** Hive boxes hold favourites, progress-photo records and routine sections. SharedPreferences holds settings and the unsaved routine and check-in drafts.

## 4. API integrations

| Integration | What it does |
|---|---|
| **Firebase Auth** | Email and password, Google Sign-In and Sign in with Apple. Sessions persist across launches. |
| **Cloud Firestore / Storage** | Backup and sync, coaching data, photos and avatars (section 3). |
| **App's own REST API** (Cloud Functions, JSON over HTTPS) | `/api/coach/**` (invites, accepting links, templates), `/api/coach/import` and `/api/form/check`. The app sends the Firebase ID token as a bearer token and the function verifies it. Requests have timeouts, and each failure maps to a named error the screens explain. |
| **Gemini API** | Called only from the functions, so the model key never ships in the app (section 6). |
| **RevenueCat** | Pro subscriptions and entitlement. |
| **Firebase Cloud Messaging** | Coaching push notifications (section 5). |
| **Remote Config / Crashlytics** | Remote Config carries the coach switch (`coach_enabled`) and the update check; Crashlytics collects crash reports. |
| **MCP endpoint** (`/mcp`) | Lets a lifter's own AI assistant read and edit their routines after pairing (OAuth). |

## 5. Multi-user workflow: coach and client

**Gating.** Coaching is off until Remote Config `coach_enabled` is on for everyone, or a `coach_access/{uid}` document exists for the account (written only from the Firebase console, `lib/services/cloud/coach_access.dart`).

1. A coach turns coaching on (Settings › Account › Be a Coach) and creates an **invite code** (valid 7 days, at most 20 unused at a time). It can be typed or shown as a QR code (`qr_flutter`) and scanned by the client (`mobile_scanner`).
2. The client opens the code, which previews the coach, and **accepts**. A function creates the `coachLinks` document and pushes a notification to the coach. A coach may have at most 50 clients.
3. The client chooses what the coach sees. Body measurements are shared only while the client leaves that switch on, and the coach's reads of it stop when it is off.
4. The coach **sends a program** (to the client's `coachPrograms` inbox). A Firestore trigger pushes it to the client, who sees it as a pending program.
5. The client **finishes a workout** (a `coachEvents` document). The coach gets a push and sees the workout, with a record notice when the client set one. The coach reads the client's Workouts, Progress (estimated 1RM chart with tappable points), Body and Check-ins tabs.
6. The coach **asks for a check-in** (one-off or weekly). The client submits photos and a note. A scheduler runs every 15 minutes to create weekly requests and send reminders.

Updates arrive live through the four `StreamProvider`s. Pushes are claimed in a server-only collection before sending, so a trigger delivered twice sends one notification.

**Push handling.** Foreground messages, background taps and the launch message are all read (`lib/services/push/push_messaging.dart`). `pushRoute` maps each notification type to the page or pages to open, and to a one-line notice if the tap cannot open its screen (signed out, link ended, or another account). Coach-side and client-side types are kept separate.

## 6. AI features

| Feature | Technology | Data used |
|---|---|---|
| **Form check** | The app sends a video of a set to `/api/form/check`. The function validates it (MP4, at most 12 MiB, at most 30 s) and asks a Gemini model for a structured critique: camera angle, a score, a summary, the top fix and per-checkpoint notes with timestamps. | The lifter's own video and chosen exercise |
| **Program import** | A coach's PDF is read by a Gemini model into a program, validated with the same parser as a manual send, then sent like any program. | The coach's PDF |
| **InBody scan** | Text is recognised on the phone (Apple Vision on iOS, Google ML Kit text recognition on Android), then parsed into body measurements. Nothing is sent anywhere. | The lifter's photo of a body-composition sheet |
| **MCP assistant link** | The lifter's own AI assistant can plan routines through the `/mcp` tools after pairing. | Routines in the lifter's account |

**Design points.** The model's response is validated before it is used, and a failed or malformed answer is not counted against the lifter's allowance. Several model IDs are configured and tried in turn when one is busy or slow (`FORM_CHECK_MODEL`, `IMPORT_MODEL`). Form checks have daily and monthly caps per account, which are currently set generously for testing (50 a day and 300 a month in `functions/src/form/check.ts`); the code comment says to lower them before general release.

## 7. Key decisions

- **Offline first.** SQLite is the source of truth and every feature except coaching, backup and AI works with no network or account. Firebase starts in the background without blocking the first frame, and if it fails the app runs as before.
- **Sync as a union.** Joining an account merges the phone's data with the account's. Records have UUIDs and conflicts go to the last writer, so signing in never loses data.
- **Server-side AI and rules.** The model key lives only in the functions, and Firestore rules deny by default, so a leaked client config exposes no data. The Firebase API keys in the repository identify the project and are not secrets.
- **Consent as data.** Backup, body-data and photo sharing are each a recorded consent that the rules and the coach screens respect.
- **Testing.** Widget and unit tests run against fakes for the account, Firestore, push, billing and the clock (`test/support/harness.dart`). Cloud Functions have their own test suite (`functions/test`), and the security rules have emulator tests.

## 8. Where to verify each claim

| Claim | Source |
|---|---|
| Provider tree, four StreamProviders | `lib/main.dart`, `lib/state/coach_streams.dart` |
| Route guard needs | `lib/widgets/route_guard.dart` |
| Window size classes, `kFormMaxWidth`, `kDockMaxWidth` | `lib/theme/layout.dart` |
| SQLite schema v9 and table list | `lib/db/schema.dart` |
| Firestore paths and access rules | `firestore.rules` |
| Storage paths | `storage.rules` |
| Functions, region, triggers, scheduler | `functions/src/index.ts` |
| Invite TTL 7 days, 20 unused invites, 50 clients | `functions/src/coach/invites.ts`, `links.ts` |
| Form check limits (12 MiB, 30 s, 50/day, 300/month) | `functions/src/form/check.ts` |
| Gemini model IDs | `functions/.env.workout-tracker-csen1114` |
| On-device InBody text recognition | `ios/Runner/AppDelegate.swift`, `android/app/build.gradle.kts`, `lib/services/inbody/` |
| Auth methods | `lib/services/cloud/firebase_auth_service.dart`, `lib/screens/account_screen.dart` |
| Push routing | `lib/services/push/push_route.dart`, `push_messaging.dart` |
| Test counts | `flutter test` output (see section 9) |

## 9. Testing

Results of the final run on 15 December 2026, on the submitted code:

| Suite | Command | Result |
|---|---|---|
| App widget, unit and database tests (393 test files) | `flutter test` | 5,540 tests passed, none failed |
| Cloud Functions | `npm --prefix functions test` | 266 passed, 0 failed |
| Static analysis | `flutter analyze` | No errors; one warning about an unused private class in the Account settings page |

The security-rules tests (`tool/firestore_rules_test`) need the Firestore emulator, Java and the Firebase CLI. They were not run for this report. The `integration_test/` device tests predate the Settings redesign and are excluded from analysis; the widget tests cover the same flows.

The widget tests drive the real app on fakes for the account, Firestore, push, billing and the clock. They cover the coach and client flows, the responsive layouts (including 360 dp phones and tablets, text scaled to 200%, and Arabic right-to-left), the form-check screen and its API errors, and the sync flows. The Cloud Functions tests cover the coach routes, the PDF import, the push triggers and check-in scheduling.
