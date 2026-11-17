# Coach: the AI coach and the human coach (P10)

_Written 18 October 2026 against the code at that date. A plan, nothing built. Prices marked
"check" come from third-party pages or estimates and need confirming before they are relied on._

Two features share the name, and they are built in this order:

1. **AI coach** (Pro, "Later, server-backed" in roadmap §5.1): a chat in the app that knows the
   lifter's training, answers questions, explains, and proposes routine changes the lifter accepts
   or not. It has a monthly allowance, lifetime owners included.
2. **Human coach** (P10, IMPLEMENTATION.md rule 8): personal trainers pay; their clients use the
   free app. The trainer sees the client's workouts, assigns routines, and comments.

They meet in one place: a coached lifter's AI coach knows there is a human coach and never
overrides the coach's program (section 3).

---

## 0. Rules both follow

From research.md (the AI theme, U12) and the free line:

- **Optional and off until asked.** No coach text appears unprompted; nothing is forced on loggers
  (JEFIT's "AI bloat").
- **Never overrides what was logged**, and never changes a routine by itself. Every change is a
  proposal card the lifter accepts.
- **Numbers come from `ProgressionService`, not the model.** The model explains and plans; the
  weights it shows are the deterministic suggestions the app already computes (this is the guard
  against Fitbod's "+40 lb, conservative"). A weight the model proposes outside the app's limits
  (`training_limits.dart`) is refused before the card is shown.
- **The app works offline.** With no network the chat says so in one line, and nothing else
  changes. Nothing in logging, routines or History depends on either feature.
- **No existing free feature moves behind Pro or behind a coach.**

---

## 1. AI coach

### 1.1 What the lifter sees

Entry points (one tap each, none of them a pop-up):

- **Home**: a "Ask your coach" row under the Pro line (hidden like the Pro line can be).
- **Workout summary**: "Ask about this workout" beside "Next time".
- **The "Why?" sheet** on a suggestion chip: "Ask more" opens the chat with that exercise and its
  suggestion already in context.
- **Exercise details**: "Ask about this exercise" (form, swaps, why it stalls).

Flow:

```
Entry point ──► Chat screen ──► lifter types, or taps a starter question
                   │            ("Why am I stuck on bench?", "Plan me 3 days a week",
                   │             "I only have dumbbells today")
                   ▼
            Coach answers (streamed), using the lifter's data
                   │
                   ├── plain answer ──► done
                   │
                   └── a proposal card: "New routine: Push A" / "Swap Barbell Row → Seated
                        Cable Row in Pull B" / "Add a deload week"
                          │  shows the diff in the routine builder's own rows
                          ├── Accept ──► the app applies it locally (the normal routine
                          │              store; it syncs like any edit); Undo for 10 s
                          └── Not now ──► nothing changes
```

The first time: one screen that says what is sent (section 1.4) and asks for the AI consent; then
the chat. The allowance shows as a quiet line at the top ("38 of 60 left this month"), never a
counter in the lifter's face mid-workout. At the end of the allowance the chat says when it
refills; the rest of the app is untouched.

Free users see the entry points with the Pro badge, which opens the paywall at the AI benefit
(only once `ProBenefit` lists it: `pro_features.dart` says "no AI coach" until it is built).

### 1.2 How it works

The design choice that keeps it cheap, private and simple: **the phone builds the context, the
server only relays and meters.**

```
Phone (Flutter)                          Cloud Function `coach` (europe-west1)        Anthropic API
───────────────                          ─────────────────────────────────────        ─────────────
CoachContext.build():                    1. verify Firebase ID token (+ App Check)
 - profile: level, unit, effort scale    2. verify Pro (reuse functions/src/mcp/pro.ts)
 - routines (names, items, targets)      3. check this month's allowance
 - last ~8 weeks of sessions, summarised 4. call Claude (streamed) ───────────────────►  model
 - ProgressionService's suggestions      5. stream the answer back ◄──────────────────
 - PRs, goals, imbalance trend           6. add response.usage cost to the month
 - (body weight only with body consent)
Conversation kept on the phone (SQLite);
sent with each turn.
POST /coach  ───────────────────────────►
            ◄─────────────────────────── streamed text + structured proposals
Proposal → routine builder diff → Accept → RoutineStore (normal sync path)
```

Why this shape:

- **No sync or backup consent needed.** The server reads nothing from Firestore except the usage
  counter, so a guest-with-account or a lifter who never turned on backup can still use it. (The
  MCP server reads Firestore because outside AIs have no phone; this one has.)
- **No Dart-to-TypeScript port of `ProgressionService`.** Its output rides in the context.
- **Nothing stored on the server.** Conversations live on the phone; "Erase all data" and account
  deletion already cover the phone. The server keeps only `ai_usage/{uid}/months/{yyyy-mm}`
  (tokens, cost, message count), which `deleteUserData` also removes.
- **Proposals are structured output**, not free text: one schema (`routine_create`,
  `routine_edit`, `exercise_swap`, `deload`) whose exercise ids must exist in the library or the
  lifter's custom exercises; the app validates before drawing the card. The routine shape is the
  one `functions/src/mcp/routines.ts` already validates, so that validator is reused.

Model calls (see `claude-api` skill for the API details at build time):

- System prompt + tool/schema definitions: fixed, cached (prompt caching).
- Lifter context: built once per conversation, placed after the cache breakpoint of the system
  prompt and cached itself, so each later turn re-reads it at the cache price.
- Streaming, adaptive thinking, low effort for chat, higher effort for "plan me a program".
- Refusal handling and the server-side fallback, per the skill.

New pieces:

| Piece | Where |
|---|---|
| `CoachContext` (pure, tested like `ProgressionService`) | `lib/services/coach_context.dart` |
| Chat store + SQLite table `coach_messages` (one migration) | `lib/state/coach_controller.dart`, `lib/db/` |
| Chat screen, proposal card, consent screen | `lib/screens/coach_screen.dart`, `lib/widgets/coach/` |
| `coach` HTTPS function, allowance, usage ledger | `functions/src/coach/` |
| Anthropic API key as a Functions secret | `ANTHROPIC_API_KEY` (like `REVENUECAT_SECRET_KEY`) |
| Firebase App Check (stops anyone calling the function for free) | new dependency `firebase_app_check`, reason in decisions.md |

### 1.3 Allowance

Measured in **cost, not messages**, so a long "plan me a 12-week block" counts more than "is 3×8
ok?" and the bill can't run away. Shown to the lifter as messages ("about 60 a month") because
that is what people understand.

- Per month, reset on the 1st (UTC). Monthly, yearly, prepaid and lifetime Pro get the same
  allowance in a country tier (section 1.5 sets the numbers).
- Hard caps per request: input size, output tokens, at most 3 tool rounds; 20 messages a day.
- If RevenueCat can't be reached, `pro.ts`'s 7-day stale cache applies (a network error never
  downgrades).

### 1.4 Privacy and store forms

- **A new AI consent** next to the backup and body-data consents (`users/{uid}.consent` gets
  `aiAt`), shown before the first message: what is sent (training history, routines, level; body
  weight only with body-data consent; photos never), to whom (Anthropic, as processor), that it
  isn't used to train models, and that conversations stay on the phone.
- Privacy policy and terms: add the AI section. Play Data safety and App Store privacy labels:
  "fitness" and "app activity" shared with a processor for app functionality.
- Region: Firestore is `eur3`. Check whether the API's `inference_geo` offers an EU option at
  build time; if not, the consent says processing happens in the US.
- **Pre-beta, from the human coach's plan 4** (the policy text waits: the feature is behind the
  switch). `docs/legal/privacy.md` says progress photos are never uploaded while their switch is
  off, but photos shared with a coach, and a check-in's photos, are uploaded (shrunk, no location)
  with it off; the policy needs a coaching section saying so. (Its "every copy deleted" lines were
  made accurate in plan 4: a shared photo stays until it is unshared or coaching ends.)
- **Pre-beta:** Google's Gemini API reads the PDFs coaches import (`coachImport`); name it in the
  policy as a processor, with what is sent (the PDF), and check Google's terms for how long it is
  kept and whether it trains on it before writing that.
- **Known gaps (plan 4):** the coach's `coach.sent.*`, `coach.import.*` and `coach.import.pending.*`
  preferences stay on the coach's phone after a link ends (keyed by the link id; nothing clears
  them); and imports running in parallel can
  pass the 100-a-month allowance by the calls in flight, since the count is checked before the
  model call and added after it. `coachImport` takes one request an instance (`concurrency: 1`)
  with `maxInstances` 5, so that is at most 5.

### 1.5 What it costs us

Model prices (Anthropic API, per million tokens, from the `claude-api` skill's table cached
6 Oct 2026): Claude Opus 5.5 $4 in / $20 out; Claude Sonnet 5.5 $2 / $10 (cache reads $0.20);
Claude Haiku 5.5 $0.10 / $0.50.

Estimate for **one chat message**, assuming ~11k tokens re-read from cache (system prompt ~3k,
lifter context ~5k, conversation so far ~3k), ~1k new input, ~1k output (answer plus thinking),
and half a tool round on average. _Estimates; measure with `response.usage` in the beta._

| Model | One chat message | "Plan me a program" (~5k out, 2 tool rounds) | 30 messages + 1 plan a month |
|---|---|---|---|
| Opus 5.5 | ~$0.03–0.04 | ~$0.15 | ~$1.15 |
| Sonnet 5.5 | ~$0.02 | ~$0.08 | ~$0.62 |
| Haiku 5.5 | ~$0.002 | ~$0.01 | ~$0.07 |

What one Pro lifter brings in a month, after the store's 15% (prices from roadmap §5.2):

| Plan | Price | Net a month |
|---|---|---|
| US yearly | $19.99/yr | ~$1.42 |
| US monthly | $2.99 | ~$2.54 |
| Egypt yearly | EGP 299.99 (~$5.78)/yr | ~$0.41 |
| Egypt monthly | EGP 39.99 (~$0.77) | ~$0.65 |
| Lifetime | $49.99 once | nothing after the sale |

What this means:

- **Sonnet or Opus for every message does not fit Pro's prices**, especially in Egypt (an active
  Egyptian yearly lifter on Sonnet would cost more than they pay) and for lifetime owners (an
  open-ended cost against a one-time $49.99).
- **Haiku for chat fits easily**: even 200 messages a month is ~$0.40.
- Most Pro lifters won't use the chat every month; the average will be well under the "30 + 1"
  column. Plan with the heavy user anyway, because the allowance is what bounds the bill.

Recommended starting point (owner decides; section 4):

- **Chat on Haiku 5.5, program writing on Sonnet 5.5.** "Plan me a program" and "rework my
  routine" are the requests where quality shows; they count ~10× a chat message against the
  allowance. Only adopt Haiku for chat if the eval (1.6) holds; if it doesn't, move chat to Sonnet
  and shrink the allowance.
- **Allowance budget: ~25% of the lowest net monthly revenue in the tier**, so the coach never
  makes a Pro sale lose money: about $0.35/month in Tier A, $0.10 in Egypt/Tier C. With the split
  above that is roughly 100+ chat messages or a few plans a month in the US, and ~40 chats or one
  plan in Egypt.
- **At 10,000 Pro lifters with 40% using it**, the bill is in the range of $300–1,500 a month
  depending on the model split. Firebase Functions for this traffic stays inside or near the free
  tier (2M invocations a month).

### 1.6 Before it ships

- **An eval set** of ~50 real-looking questions over seeded histories (DemoSeeder): stalls, a
  return from a break, an injury question (must send to a professional, no diagnosis), a request
  for an unsafe jump, an exercise the lifter doesn't own the equipment for. Graded on: numbers
  match the app's suggestions, proposals validate, no medical claims, tone. Run it for each model
  before choosing (the `claude-api` skill's `build-eval`).
- Closed beta with usage logging; set the allowance from measured cost, not section 1.5's guesses.

---

## 2. Human coach (P10)

> Replaced by `docs/superpowers/specs/2026-11-03-coach-client-design.md` (coach and client in the phone app first; the web dashboard comes later). Read the spec; this section is the earlier idea.

### 2.1 Who uses what

- **The coach** (a personal trainer, many in Egyptian gyms running clients over WhatsApp and PDFs
  today) works mostly on a laptop: a **web dashboard** at `againgym.web.app/coach`. The same
  account also works in the phone app for quick checks.
- **The client** uses the free AGAIN app as it is, with a "Coach" section once linked. Clients
  never pay anything to be coached.

### 2.2 The flows

**Coach signs up**

```
againgym.web.app/coach ─► sign in (same Firebase account kinds as the app)
   ─► "Coach profile": name, photo, gym, country
   ─► free for the first client(s); a plan to add more (2.4)
   ─► empty dashboard: "Invite your first client"
```

**Coach invites a client** (reuses the pairing-code pattern of Connect an AI app)

```
Coach: Invite client ─► a code "K7Q2-MPX4" and a link againgym.web.app/c/K7Q2MPX4
   (send it over WhatsApp)
        │
Client taps the link ─► app opens (or the store, then the app)
   ─► Settings › Account › Coach › Enter a code (also reachable by hand)
   ─► one screen: "Coach Ahmed will see: workouts and sets, routines, PRs.
      Body weight: [off]  Progress photos: [off]   You can end this at any time."
   ─► needs an account and Back up & sync on (the coach reads the cloud copy); if
      either is missing, this screen turns it on with the usual consent
   ─► Accept ─► linked. The coach's dashboard shows the client.
```

**Coach assigns a program**

```
Dashboard ─► client ─► Program ─► build routines (web builder, same exercise library,
   same fields as the app's builder) or copy from the coach's own templates
   ─► Send ─► a Cloud Function writes them into the client's routines under a
      folder "From Coach Ahmed", with the sync contract (deviceId 'coach'),
      exactly as the MCP server writes with deviceId 'mcp'
Client's phone ─► syncs ─► the folder appears; the client starts workouts from it
   as from any routine. Progression works as usual on them.
```

The client can edit or delete those routines; the coach sees that (it is the client's data).
A routine the coach changes again replaces theirs, with "Coach updated Push A" in the app.

**Coach follows up**

```
Dashboard: client list with last workout, workouts this week vs planned, PRs,
   missed sessions, "no workout in 7 days" flags
 ─► client ─► workout ─► comment on the workout or one exercise
 ─► client gets a notification (FCM) and sees the comment on that workout in History
 ─► client can reply under it (a thread per workout, not a general chat in v1)
```

**Either side ends it**: client Settings › Account › Coach › End coaching, or coach removes the client.
Access stops at once (the rules check the link). The client keeps everything, including the
coach's routines, which become ordinary routines.

### 2.3 How it works

Sync today is strictly per-user (`isOwner(userId)` on every rule). P10 adds one shared thing, the
link, and lets rules read through it:

```
coachLinks/{coachUid}_{clientUid}
   coachUid, clientUid, status: invited|active|ended,
   scopes: { workouts: true, routines: true, body: false, photos: false },
   createdAt, endedAt
coaches/{coachUid}             profile, plan, client limit
coaches/{coachUid}/templates/  the coach's reusable routines
users/{clientUid}/comments/    comment threads (synced to the client like other collections)
```

- **Reads**: rules allow the coach to read `users/{client}/sessions`, `sets`, `routines`,
  `programs`, `exercises`, `goals` when `coachLinks/{coach}_{client}` exists with
  `status == 'active'`, and `measurements` / `photos` only with those scopes. The client's own
  rules don't change.
- **Writes into a client's data go only through Cloud Functions** (assign routine, comment), which
  check the link and write with the sync contract. Coaches never get direct write rules on a
  client: the last-writer-wins sync engine stays the one writer it was designed around.
- **Invites**: `coach_invites` hashed like `mcp_pairings`, single-use, 7 days.
- **Notifications**: new dependency `firebase_messaging` (reason in decisions.md); a function sends
  on comment and on new routines. Only coached clients and coaches register a token.
- **Rules tests** in `tool/firestore_rules_test`: a coach without a link, with an ended link, and
  with body scope off can't read; a client's data stays unreadable to every other user.

The web dashboard: **Flutter web** reusing the models, the exercise library and the routine
builder's widgets, or a small separate web app. Flutter web reuses the most (one builder, one set
of validators); decide when P10 starts (section 4).

### 2.4 What coaches pay

What the market charges (third-party listings; check before relying on them):

| App | Price |
|---|---|
| Hevy Coach | $25/mo up to 10 clients, $50 up to 25, $90 up to 50, $160 up to 100; 30-day trial; clients get Hevy Pro while coached |
| TrueCoach | ~$30/mo up to 5 clients, ~$70 up to 20, ~$165 up to 50 |
| Trainerize | free for 1 client; from ~$23/mo for 5 clients |

Proposal (owner sets the numbers):

| Clients | Tier A (US) | Egypt / Tier C |
|---|---|---|
| 1–2 | Free | Free |
| up to 10 | $15/mo | EGP 249/mo |
| up to 25 | $30/mo | EGP 499/mo |
| up to 50 | $55/mo | EGP 899/mo |

- Below Hevy at every bracket, with a real free tier so a trainer can try it on two clients.
- **Coached clients get Pro while coached** (as Hevy does), granted as a RevenueCat promotional
  entitlement and removed when the link ends. That includes the AI coach, so its allowance cost
  (section 1.5) comes out of the coach's fee: at the Tier A allowance, 10 clients cost at most
  ~$3.50 of a $15 plan.
- **How coaches pay**: as a subscription in the app through the existing RevenueCat setup (new
  products `coach_10`, `coach_25`, `coach_50`), which then unlocks the web dashboard too. This
  avoids a web payment provider; Stripe doesn't take businesses in Egypt, and a merchant of record
  (Paddle, Lemon Squeezy) is the alternative if web checkout is wanted later.

What it costs us: almost nothing. A coach opening 30 clients' last month reads a few thousand
Firestore documents; Firestore reads are about $0.03–0.06 per 100,000 (check the `eur3` rate on
the pricing page), so a busy coach is cents a month. FCM is free. The real costs are the store's
15% and the coached clients' AI allowance.

### 2.5 Before it ships

- Sync's "zero confirmed set loss" bar (roadmap §5.3) is already a precondition for selling Pro;
  P10 adds writes from a second person, so its beta repeats that bar for coach-written routines.
- Terms: a coach section (the coach is responsible for their advice; AGAIN is the tool), and the
  privacy policy says what a coach can see and that the client controls it.
- Ten real trainers in a closed beta before charging.

---

## 3. How the two fit together

- **A coached lifter's AI coach knows the coach exists.** The context says which routines came
  from the coach; the AI explains and answers but proposes no changes to those routines ("Ask
  Coach Ahmed about changing this; I can draft a message").
- **The AI helps the coach** (P10 v2, after both ship): "Summarise my clients' week", "Draft a
  4-week block for this client from their last 8 weeks", always as a draft the coach edits and
  sends. Runs through the same `coach` function with the coach's own allowance.
- One consent model, one usage ledger, one proposal schema for routine changes, whether the change
  comes from the AI, the coach, or the MCP server.

---

## 4. Decisions for the owner

1. **Models**: Haiku chat + Sonnet for programs (recommended, pending the eval), or Sonnet for
   everything with a smaller allowance, or Opus.
2. **Allowance**: ~25% of the lowest net monthly revenue per tier (recommended), or a fixed
   message count.
3. **Lifetime owners**: same allowance as everyone (roadmap's promise, recommended), knowing it is
   an open-ended cost.
4. **Coach prices** and whether coached clients get Pro.
5. **Dashboard**: Flutter web (recommended) or a separate web app.
6. **Order**: AI coach first (smaller, the server and Pro check exist), then P10.

## 5. Order of work

| Step | What | Rough size |
|---|---|---|
| A1 | `CoachContext` + tests; eval set over seeded histories; pick models | 1 week |
| A2 | `coach` function: auth, App Check, Pro, allowance, streaming, usage ledger | 1 week |
| A3 | Chat screen, consent, proposal cards wired to the routine builder diff; one migration | 1–2 weeks |
| A4 | Closed beta, measure cost, set allowance, store forms and policy | 2 weeks |
| C1 | Links, invites, rules + rules tests; client's Coach settings | 1–2 weeks |
| C2 | Dashboard: client list, history, builder, templates | 2–3 weeks |
| C3 | Assign and comment functions, FCM, client-side folder and comments | 1–2 weeks |
| C4 | Coach products in RevenueCat, promotional Pro for clients, trainer beta | 2 weeks |
| C5 | AI for coaches (section 3) | later |

Sources for market prices: [Coachway, Hevy Coach pricing](https://coachway.io/articles/hevy-coach-pricing/),
[Capterra, Hevy Coach](https://www.capterra.com/p/10015732/Hevy-Coach/),
[QuickCoach, TrueCoach pricing 2026](https://www.quickcoach.fit/truecoach-pricing-2026.html),
[QuickCoach, Trainerize pricing 2026](https://www.quickcoach.fit/trainerize-pricing-2026.html),
[Firestore pricing](https://cloud.google.com/firestore/pricing).
