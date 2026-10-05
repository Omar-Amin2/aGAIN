# Competitive analysis and gap plan

**Sources:** competitor research (checked 5-6 Oct 2026), review-sentiment analysis (6,031 US/UK/CA/AU App Store reviews dated 1 Jan 2025 to 4 Oct 2026, plus 2,114 reviews from the EG/SA/AE/IN storefronts), and the architecture audit of `/Users/omaric/Developer/workout_tracker`.

**Conventions:** prices are US App Store, Oct 2026, unless noted. **[weak]** marks a claim whose source is secondary, conflicting, written by a competitor, or only inferred. Full caveats are at the end.

---

## 1. Competitor comparison

| App | Free tier | Paid price (US) | Best at | Biggest complaints | Level adaptation | Rest timer |
|---|---|---|---|---|---|---|
| **Strong** | <ul><li>Includes: unlimited logging and history, Watch app, supersets, RPE, W/D/F set tags, CSV export.</li><li>Limits: 3 templates and no graphs.</li><li>Account required since 6.0.</li></ul> | <ul><li>$4.99/mo</li><li>$29.99/yr (a $23.99 SKU is also listed)</li><li>$99.99 lifetime (not always offered; a $79.99 SKU is also listed)</li></ul> | <ul><li>Fastest tap logging (custom keypad with steppers, Next and RPE keys)</li><li>Last time's numbers on every set row</li><li>Sticky exercise notes</li><li>No ads and no social feed</li></ul> | <ul><li>Watch/phone Live Sync loses sets: 43% of written 1-3★ reviews since Jan 2025 (n=306).</li><li>6.0 redesign regressions.</li><li>Forced account, then mass logouts in Mar 2025 that left accounts empty.</li><li>3-template cap and paywalled graphs.</li><li>Timer bugs.</li><li>"Hasn't changed in 5+ years."</li></ul> | None. No onboarding questions, no programs and no progression. Every level sees the same UI. | <ul><li>Starts automatically. Default 2:00.</li><li>Set per exercise, with separate warm-up and working values.</li><li>6.0 put an inline timer row under every set, which users disliked; a "simple mode" brings back the single timer.</li><li>Live Activity only since Aug 2026.</li><li>No global off switch.</li></ul> |
| **Hevy** | <ul><li>No ads. Unlimited logging.</li><li>Limits: 4 routines, 7 custom exercises, 3 months of graphs, and only bodyweight and waist for measurements.</li></ul> | <ul><li>$2.99/mo</li><li>$23.99/yr</li><li>$74.99 lifetime</li></ul> | <ul><li>Generous free tier and the cheapest Pro</li><li>Social accountability</li><li>Android, Wear OS and web on equal footing</li><li>Strong CSV import, API, ChatGPT/Claude link</li></ul> | <ul><li>The feed can't be removed.</li><li>Routine cap and 3-month graph window.</li><li>Watch sync breaks.</li><li>No per-hand vs total dumbbell weight.</li><li>No exercise-level sticky notes.</li><li>RPE only, no RIR.</li><li>Thin programming for advanced lifters.</li></ul> | <ul><li>Free library of 26 routines, tagged by level.</li><li>Trainer (Pro, Feb 2026): 6 setup questions, then double progression.</li></ul> | <ul><li>Set per exercise. Starts automatically. ±15 s. Can be turned off per exercise.</li><li>Free Live Activity with "complete set" on the lock screen.</li><li>No separate warm-up vs working rest.</li></ul> |
| **Fitbod** | None. A long quiz ends in a hard paywall with a 7-day trial. | <ul><li>$15.99/mo</li><li>$95.99/yr</li><li>No lifetime plan</li></ul> | <ul><li>Tells you what to do today: recovery-aware generated workouts with weights filled in</li><li>Equipment profiles</li><li>Video library</li></ul> | <ul><li>Billing and trust: surprise paywall, charges after cancelling (Trustpilot 3.1).</li><li>Erratic AI Coach jumps (+40 lb labelled "conservative").</li><li>Isolation lifts ordered before compounds.</li><li>Owned equipment ignored.</li></ul> | Deepest of the group: goal, level, equipment, days and body stats. Level controls which exercises appear. RIR prompts adjust the load. | <ul><li>Starts automatically. Length is generated per exercise from the goal.</li><li>Edits don't carry over to the next workout.</li><li>No global default.</li></ul> |
| **JEFIT** | Ad-supported. Includes logging, history, routines and 1,400+ exercises. | <ul><li>$12.99/mo</li><li>$69.99/yr (about $52.49 for a discounted first year)</li><li>No lifetime plan</li></ul> | <ul><li>Periodized Adaptive Plan</li><li>Deep analytics (NSPI score, BodyMap)</li><li>Web routine builder</li><li>Apps for both Apple Watch and Wear OS</li></ul> | <ul><li>v17 "AI bloat" forced on loggers, plus upsell pop-ups.</li><li>Routines wiped for some users.</li><li>Needs internet to open.</li><li>Constant UI changes.</li><li>Rest resets to 45 s.</li><li>2020 breach of about 9M accounts.</li></ul> | <ul><li>Onboarding rebuilt in 2026: goal, level, days, equipment, injuries.</li><li>4-phase mesocycle with a deload (Elite only).</li></ul> | <ul><li>Set globally, per exercise or per set.</li><li>+15 s offers to save the new rest.</li><li>5-second warning.</li><li>Live Activity.</li></ul> |
| **Boostcamp** | No ads. Free named programs (nSuns, GZCLP, 5/3/1), plate calculator and RPE/RIR. | <ul><li>$14.99/mo</li><li>$59.99/yr</li><li>Other App Store tiers listed</li></ul> | Free canonical programs, with every percentage set calculated from your training max | <ul><li>Painful custom program builder.</li><li>Web and mobile don't sync properly.</li><li>The app reloads when you switch apps; one user lost a year of data.</li><li>Timer forgets custom durations.</li><li>No watch app.</li></ul> | Programs filtered by level, goal and days, and each program runs its own progression. Pro adds a questionnaire-built plan. | <ul><li>Starts automatically. Free.</li><li>Live Activity, which users say often fails.</li></ul> |
| **StrongLifts 5x5** | None since 2025. History is locked without a subscription. | <ul><li>$11.99/mo</li><li>$29.99/quarter</li><li>$59.99/yr</li><li>$4.99/week</li><li>$239.99 for 5 years</li></ul> | <ul><li>Guided linear progression with automatic deloads</li><li>Log the next set from the notification</li><li>Strong Watch app</li></ul> | <ul><li>A subscription for a free, public-domain program.</li><li>Locked out of your own history.</li><li>The $9.99 Power Pack is no longer honored.</li></ul> | <ul><li>Starting weights from your stats.</li><li>Novice linear progression, then Madcow.</li></ul> | <ul><li>Depends on the result: 3 min after a successful set, 5 min after a failed one.</li><li>Several alerts per rest.</li></ul> |
| **Liftoff** | Logging, ranks and streaks are free, with ads. Reports conflict on whether rank calculations are capped [weak]. | <ul><li>About $79.99/yr</li><li>$12.99 and $14.99 monthly items listed [weak]</li><li>In-app currency</li></ul> | Ranks and leagues that get beginners into the gym | <ul><li>Rank accuracy.</li><li>Trials convert to annual with no refunds.</li><li>61-step onboarding funnel.</li><li>Can't pause the workout or skip an exercise.</li></ul> | AI plan generator. Ranks scale to your bodyweight and sex. | <ul><li>One global default.</li><li>Lock Screen timer.</li></ul> |
| **Gravl** | 3 workouts, then a hard paywall. | <ul><li>$14.99/mo</li><li>$34.99/quarter</li><li>$59.99-89.99/yr</li></ul> | <ul><li>Explainable progression: an "Insights" panel on every target weight</li><li>Watch apps for Apple Watch, Wear OS and Garmin</li></ul> | <ul><li>Paywall after a 29-step onboarding.</li><li>Gets repetitive after a month.</li><li>Android crashes.</li><li>Bad estimates across equipment types.</li></ul> | 4 levels, plus goal, days, equipment and split. Level seeds your starting e1RM. | <ul><li>Defaults: 90 s for isolation, 120 s for compounds.</li><li>Starts automatically.</li><li>Runs on the watch.</li></ul> |
| **Alpha Progression** | No ads and no account. Unlimited logging, 795 video exercises, manual plans and CSV export. | <ul><li>$12.99/mo</li><li>$79.99/yr (14-day trial)</li><li>No lifetime plan</li></ul> | <ul><li>Set-by-set recommendations that respect your gym's actual weights</li><li>Hypertrophy periodization with RIR</li></ul> | <ul><li>Charts are paywalled.</li><li>No watch app.</li><li>No import from Strong or Hevy.</li><li>Steep learning curve.</li></ul> | Generator by experience, goal and equipment. Beginners get more automation. | <ul><li>Starts automatically. Durations set by exercise type.</li><li>Counts up past zero.</li><li>Live Activity.</li></ul> |
| *Ours (today)* | Everything. Nothing is monetized. | n/a | <ul><li>Left/right logging with a weaker side</li><li>Sticky notes and machine photos</li><li>Free plate loadout and charts</li><li>Data stored on the device</li></ul> | Not launched yet. Defects found in the audit: <ul><li>Duration inflates after a resume.</li><li>Rest-alert cancel and race bugs.</li><li>Sign-up is required but the account exists only on the device.</li></ul> | None | <ul><li>Set per exercise (routine value, or the 90 s Settings default).</li><li>Starts automatically. ±15 s. End-of-rest notification.</li><li>Same rest for every set, including the last.</li></ul> |

---

## 2. Gaps we can win, ranked by impact

**How these are ranked:** how often the pain appears in low-star reviews and switching reasons, multiplied by how directly it decides whether someone switches or stays.

**Status** says how much of the gap our app already covers: **Built**, **Partial**, or **Not started**.

### 1. Reliable offline logging with no forced account, and data you own (Status: Partial)

**The gap**

No major logger combines all of these:
- logging that works without a network,
- no forced account,
- free import and export in both directions.

Where each competitor falls short:
- Strong forces an account and loses sets during sync.
- JEFIT won't open without internet.
- StrongLifts locks your history behind the subscription.
- Hevy's Strong import brings in workouts only.
- Alpha has no import.

**Evidence**
- Sync and data-loss complaints appear in about 13% of 1-2★ reviews across apps, and crashes in 14%.
- Watch or sync problems appear in 43% of Strong's written 1-3★ reviews (n=306).
- Strong's mass logouts in Mar 2025 cost one user 800+ workouts.
- One Boostcamp user lost a year of data.
- History trapped inside an app is the main stated reason people *don't* switch.

**Audience:** intermediate and advanced lifters with years of logs.

**What we have**
- sqflite on the device, so logging needs no network.

**What's wrong or missing**
- Sign-up is mandatory, but the account lives only on the device. Data isn't even scoped per user: no table has a `user_id` (`database_helper.dart:99`). The account adds friction and protects nothing.
- There is no CSV export, no import and no backup. Losing the phone loses everything.
- The README says "fully offline", but `DemoService` downloads images from GitHub.

**Actions**
- Make the account optional, or drop multi-account support.
- Add CSV export, plus import of Strong and Hevy CSV files.
- Add backup to a file or Google Drive.
- Prefetch demo images.
- Don't build a watch app until sync can be conflict-free.

### 2. A rest timer that stays out of the way, with per-set control (Status: Partial; the best fit with work already planned)

**The gap**

No app combines all of these:
- a default rest per exercise,
- overrides for individual sets,
- one timer for the active set (not a row under every set),
- a global off switch,
- reliable countdowns in the background.

Where each competitor falls short:
- Strong's inline timer rows under every set are disliked.
- Hevy has no separate warm-up vs working rest.
- Fitbod doesn't keep your edits.
- JEFIT resets to 45 s.
- Boostcamp forgets custom durations.

**Evidence**
- About 255 of 6,031 reviews mention timers. About 29% of those are 1-2★, and Strong accounts for nearly half.
- A Strong lifetime buyer left for Hevy over the missing Live Activity in Apr 2026.

**Audience:** all levels.

**What we have**
- Rest per exercise in routines, plus a "one for all" mode.
- Starts automatically when a set is logged, with ±15 s, presets and a local notification.
- A single panel rather than a row under every set, which already avoids Strong's clutter mistake.

**Planned**
- Per-set rest: a v4 `set_rest_seconds` JSON column, with set 1 as the default. This directly supports a different rest after a top set than after back-off sets.

**Fix first**
- Lowering the timer to 0 with −15 doesn't cancel the scheduled notification (`rest_timer_controller.dart:66`).
- A scheduling race fires the notification even after the rest was skipped (`rest_alert_service.dart:60`).
- When idle, the panel shows the Settings default instead of the current exercise's rest (`active_session_screen.dart:327`).
- Rest still starts after the final set.
- On Android, the system "Alarms & reminders" page opens in the middle of the first workout (`rest_alert_service.dart:52`).
- The alerts toggle is read only once per workout.

**Add**
- A global "timers off" switch.
- "No rest after the last set", or a separate rest before the next exercise. Strong users value timing rest between sets separately from rest between exercises.
- A lock-screen "complete set" action. Strong lacks it; Hevy has it free.

**Note:** warm-up vs working rest (which Strong has) needs set types first; see table stakes. A per-set-number override is not the same thing.

### 3. A free tier that covers a real split, with charts included (Status: Built, because nothing is paywalled)

**The gap**
- Strong: 3 templates and no graphs at all for free users.
- Hevy: 4 routines and only 3 months of graphs.
- Alpha: charts are Pro.
- Fitbod, Gravl and StrongLifts: hard paywalls.

**Evidence**
- Pricing, paywall or billing language appears in 51% of 1-2★ reviews (40% without StrongLifts).
- Strong's 3-template cap is its most-cited paywall complaint, because PPL and upper/lower splits need 4-6 templates.
- Hevy's 3-month graph window is its most-mentioned free-tier limit.

**Audience:** intermediate lifters running PPL or 5-6 day splits.

**What we have:** unlimited routines, unlimited custom exercises, free Trends (8-week volume, volume by muscle, e1RM, PRs) and a free plate loadout.

**Action:** treat this as a public commitment. If we ever charge, charge only for what users accept paying for (see section 4).

### 4. A guided start for beginners that doesn't bloat the logger (Status: Not started; building blocks exist)

**The gap**
- Strong has no onboarding.
- Fitbod, Gravl and Liftoff run long quizzes that end at a paywall, which users resent.
- JEFIT's forced AI drives loggers away.

Nobody offers a short, free setup that knows your level, seeds a starter routine, and then gets out of the way.

**Evidence**
- The beginner theme is "very common" in reviews: demo videos come up in about 190 reviews, muscle maps in about 110, and exercise swaps in about 70.
- PureGym's UK Fitness Report 2025/26: 12% of gym-goers find gyms intimidating, and 53% of those say they don't know how to use the equipment.
- New Strong users discover the 3-template paywall only after onboarding.

**Audience:** beginners, with a level choice that lets advanced users keep a plain logbook.

**What we have**
- 866 exercises with instructions and start/end demo images.
- A first-run empty state.
- Sign-up goes straight to the main tabs (`auth_screen.dart:50-57`).

**Plan (from the audit)**
- An `ExperienceLevel` setting in `SettingsController`, keyed per user.
- Three or four questions after sign-up: level, goal, days per week, equipment.
- Seed a starter routine for the chosen level.
- Show or hide the RPE row, plate loadout, per-exercise rest and 1RM sections by level.
- Restore the per-exercise `level` field that `tool/import_exercises.py:47-56` currently drops.
- Make the hard-coded defaults depend on level: 3x10 at 0 kg, reps 10, and 90 s (which appears in 3 places).
- Never end onboarding on a paywall.
- Consider synonym-aware search, since Strong's literal search is a beginner pain. Our search matches word prefixes; whether it handles reordered words wasn't checked.

### 5. Left/right logging for one-arm and one-leg work, with correct volume (Status: Built)

**The gap**
- Strong has none, and users keep asking.
- Hevy lists "single vs double weight logging" as under investigation (Jul 2026).
- Liftoff handles it poorly.
- Fitbod only labels dumbbell weight as per dumbbell.

**Evidence:** the review analysis calls left/right tracking "one of the most repeated asks" across Hevy, RP, StrongLifts and Strong. It is also on Strong's list of missing basics.

**Audience:** intermediate and advanced lifters, and anyone rehabbing a weaker side.

**What we have:** a single-side switch, a weaker-side setting, left and right rows, a Log set button that knows which side is next, and `set_entries.side` in the database.

**Remaining work**
- Check that volume and PR math is right per side, and per hand vs total for dumbbells.
- Show left/right imbalance in Trends.
- Fix the double-tap race that can log the same side twice (`active_session_screen.dart:717`).
- Lead with this feature in marketing.

### 6. Per-exercise setup memory: sticky notes and machine photos (Status: Built)

**The gap**
- Strong's sticky notes are reportedly its top reason people stay, but Strong's custom exercises can't have photos.
- Hevy keeps notes only at routine level. Exercise-level notes are on its July 2026 "on radar" list.

**Evidence:** **[weak]** the "top retention reason" claim comes from an indie competitor's GitHub summary of r/StrongApp, not from reading Reddit directly. The Hevy roadmap item comes from Hevy itself.

**Audience:** intermediate.

**What we have:** exercise notes with quick-cue chips, and a machine photo from the camera or photo library.

**Next:** variants per gym, later.

### 7. Muscle-level analytics that are free and correct (Status: Partial)

**The gap**

Strong:
- has no weekly sets per muscle (reportedly its most-upvoted missing feature),
- lumps muscles into coarse categories,
- stops rep records at 12,
- has had PR and volume math errors.

Hevy has sets per muscle, but free users only see 3 months.

**Evidence:** the wishlist asks for rep records up to 20, an all-time best shown next to "previous", and a way to undo a wrong PR. **[weak]** "most-upvoted" is a secondary source.

**Audience:** intermediate and advanced.

**What we have:** volume by muscle group, 8-week volume, Epley e1RM, the top 8 PRs, and goals.

**Add**
- Weekly hard sets per muscle, with target bands.
- Secondary muscles from free-exercise-db.
- A rep-max table beyond 12 reps.
- Volume rules for bodyweight exercises.

**Fix:** 1RM goal progress counts sets from unfinished workouts (`stats_service.dart:155`).

### 8. Opt-in progression suggestions that explain themselves (Status: Not started; inputs exist)

**The gap**
- Plain loggers never suggest the next weight, which is a reason people move to Alpha Progression or RP Hypertrophy.
- AI planners overshoot (Fitbod's +40 lb) or are forced on users (JEFIT).
- Gravl's explanation panel on each target weight gets praise.
- Hevy's double progression is Pro only.

**Evidence:** the switching reasons, plus the AI theme: users want AI to be optional, explain its reasoning, never override what they logged, and stay within safe limits.

**Audience:** beginners and intermediates.

**What we have:** routine target sets, reps and weight; per-set RPE; and Epley e1RM in `StatsService`.

**Rule to start with**
- If every target rep was hit at RPE 8 or lower, suggest +2.5 kg on upper-body lifts or +5 kg on lower-body lifts (or the next equipment step).
- If the target is missed twice, hold the weight.
- Always show why, and cap the size of any increase.
- On by default for beginners, off by default for advanced users.

**Depends on:** showing previous values on each set (table stake #1).

### 9. Workout-flow fixes: pause, honest duration, skip without losing the routine (Status: Partial)

**The gap**
- Strong has no pause, and updating the template deletes any exercise you skipped.
- Liftoff and JEFIT have no pause either.
- Nobody cleanly offers both "skip but keep it in the routine" and "save as a new routine".

**Evidence:** **[weak]** the count of about 15 r/StrongApp pause requests is secondary. The JEFIT and Liftoff complaints come from App Store reviews.

**Audience:** intermediate.

**What we have**
- Resume and Discard for unfinished workouts.
- Sessions never rewrite routines, so we don't have Strong's destructive behaviour.

**What's broken:** a resumed workout saves wall-clock time, which can be 20+ hours (`active_session_controller.dart:265`). Fixing this is effectively the pause feature.

**Add**
- Pause.
- At the end of a workout, a choice: update the routine, save as a new routine, or keep the original, with skipped exercises kept.
- An option to save rest changes made mid-workout.

### 10. Arabic, Android-first, and priced for Egypt (Status: Not started)

**The gap**
- Egyptian reviewers ask for an Arabic UI, more home and resistance-band exercises, and more free routines.
- Hevy's lifetime price isn't discounted in Egypt: EGP 3,999.99 (about $77), which is about 57% of a month's minimum wage.

**Evidence**
- Egypt is about 84% Android (StatCounter, Oct 2025).
- Hevy dominates the Egypt review feed because its free tier works without paying and has no ads: 205 reviews, vs 8 for Strong and 5 for Fitbod.
- **[weak]** Google Play reviews and prices were not checked. The non-Hevy Egypt samples are tiny. Whether competitors already ship Arabic wasn't checked; StrongLifts has 20 languages and Alpha 13.

**Audience:** all levels, in our home market.

**What we have**
- A language placeholder in Settings. Flutter supports RTL and localization.
- free-exercise-db includes bodyweight, band and kettlebell equipment; check that our import kept them.

**Android must-fix:** the exact-alarm permission flow. Google Play policy restricts `SCHEDULE_EXACT_ALARM` to alarm and clock apps.

---

## 3. Table stakes: what nearly every serious competitor has and we lack

1. **Last session's values on every set row, filled in automatically.** Strong, Hevy, JEFIT, Boostcamp and Alpha show them; Fitbod, StrongLifts and Gravl fill in the prescribed values instead. The audit never mentions this, and the session shows only the routine target. **Check the code. If it's missing, this is the top priority**, since Strong users say it is what keeps their progressive overload honest.
2. **Set types (warm-up, drop, failure), excluded from PRs and volume.** Strong, Hevy, JEFIT, Boostcamp and Liftoff have them; Fitbod and Alpha handle warm-ups. `set_entries` has no type column. Warm-up rest needs this too.
3. **Supersets and circuits.** Strong, Hevy, Fitbod, JEFIT, Boostcamp, Liftoff, Gravl and Alpha all have them (Alpha's may be Pro **[weak]**). Not in the audit. They also change how rest works, for example resting only after the pair.
4. **A live rest countdown on the lock screen** (iOS Live Activity, Android ongoing notification). Strong (since Aug 2026), Hevy, Fitbod, JEFIT, Boostcamp, Alpha and Liftoff have one, and StrongLifts logs sets from its notification. We have only an end-of-rest notification.
5. **CSV export.** Strong, Hevy, Fitbod and Alpha have it, and JEFIT has export (per support complaints). We have none. Importing Strong's CSV is the norm for challengers (Hevy, Liftoff).
6. **Cloud backup or sync.** Every competitor with accounts has it. We store data only on the device.
7. **Timed, duration and distance exercises** (planks, cardio). Hevy has 8 exercise types, Strong has a time metric, and Fitbod and JEFIT have interval timers. Our schema requires `actual_reps > 0` and has no duration field.
8. **Starter routines or programs.** Hevy, Boostcamp, JEFIT and StrongLifts have libraries, Strong ships example templates, and Fitbod, Gravl and Alpha generate plans. We show only an empty state.
9. **A PR flag during the workout.** Strong, Hevy, Boostcamp and JEFIT flag PRs as you log. We compute PRs only in Trends.
10. **Apple Health and Health Connect sync.** Strong, Hevy, Fitbod, Gravl and Liftoff have it. We have none.
11. **Renaming and deleting custom exercises.** Strong supports rename again since 6.1.1. We support neither.
12. **Body-measurement history.** Hevy (bodyweight and waist free), Alpha, Liftoff and Strong (PRO) have it. We store a single height and weight row with no history.

**Common but not universal; defer:**
- **Smartwatch app.** Boostcamp and Alpha have none and still rate 4.8-4.9, and watch sync is the category's #1 complaint. Ship one only when sync is conflict-free.
- **Warm-up calculator.** Common, but usually paid.
- **Web app.** Hevy, JEFIT and Boostcamp have one.

**Already at parity or ahead:** exercise demos and instructions, RPE, plate calculator (free, ahead of Strong), history editing, finish summary, and goals.

**Not covered by the research [weak]:** the dark-mode switch is disabled in Settings. The research doesn't discuss dark mode, but Strong ships theming.

---

## 4. Pricing landscape and what users consider fair

| App | Model | Monthly | Yearly | Lifetime |
|---|---|---|---|---|
| Hevy | Freemium, no ads | $2.99 | $23.99 | $74.99 |
| Strong | Freemium, no ads | $4.99 | $29.99 (a $23.99 SKU is also listed) | $99.99 (a $79.99 SKU is also listed; not always offered) |
| StrongLifts | Paid only | $11.99 | $59.99 | 5 years for $239.99 |
| JEFIT | Freemium with ads | $12.99 | $69.99 | — |
| Alpha Progression | Freemium, no ads | $12.99 | $79.99 | — |
| Boostcamp | Freemium, no ads | $14.99 | $59.99 | — |
| Liftoff | Freemium with ads and in-app purchases | $12.99-14.99 [weak] | ~$79.99 | — |
| Gravl | 3 free workouts | $14.99 | $59.99-89.99 | — |
| Fitbod | Hard paywall | $15.99 | $95.99 | — (an occasional ~$359.99 promo is unverified [weak]) |

**Two price bands**
- Pure loggers cost $24-30 a year and offer a $75-100 lifetime.
- Apps that program or coach you cost $60-96 a year and offer no lifetime.

### What users consider fair

**Never paywall these:**
- logging sets,
- viewing your own history,
- exporting your data,
- the basic rest timer,
- looking around the app before paying.

Breaking these rules produces the angriest reviews: StrongLifts locking history, and Fitbod's paywall at the end of its onboarding quiz.

**Tolerated with grumbling:** routine caps of 3-4, Hevy's 7 custom exercises, and Hevy's 3-month chart window. Strong's 3-template cap is the most resented of these.

**Users accept paying for:** AI programming, advanced analytics, coach programs, and unlimited templates.

**Lifetime is strongly preferred, and must be honored forever.** The StrongLifts Power Pack revocation brought a wave of 1★ reviews calling it bait-and-switch. Price points users mention: "$10-20 one-time"; for Strong specifically, "$40-50 once" **[weak: individual reviews]**.

**Hevy is the reference for fair:** no ads, no nagging, cheap Pro. Fitbod at $15.99/mo is called "hideously expensive" compared with ChatGPT. RP is "a great app at an offensive price."

**Billing hygiene matters as much as price:**
- trial reminders,
- one-tap cancel,
- billing through the app store. Fitbod's web purchases don't appear in Apple Subscriptions, so users can't find where to cancel.

**Nagging costs ratings:** upgrade pop-ups at workout start (JEFIT) and daily rating prompts (Fitbod) lead to 1★ reviews left in protest.

### Egypt (App Store, Oct 2026; about EGP 51.9 to the dollar)

| App | Monthly | Yearly | Lifetime |
|---|---|---|---|
| Hevy | EGP 47.99 (~$0.92) | EGP 389.99 (~$7.50, about a third of the US price) | EGP 3,999.99 (~$77, not discounted) |
| Strong | EGP 97.99-104.99 | EGP 479.99-619.99 | EGP 3,999.99-4,999.99 |
| Alpha Progression | EGP 399.99 | EGP 2,499.99 (~$48) | — |

**Local context**
- The private-sector minimum wage is EGP 7,000 a month.
- A budget Cairo gym costs about EGP 500-1,500 a month.
- So Hevy's yearly plan is about 5.6% of a month's minimum wage, and less than one month at a budget gym.

**Researcher's own estimate, not sourced [weak]**
- What reads as affordable: about EGP 30-60/mo, EGP 300-450/yr, and a lifetime around EGP 1,000-1,500.
- Ads are tolerated less than a cheap subscription.

Google Play prices were not checked, even though about 84% of Egyptian phones run Android.

### What this means for us

- Keep everything that is in the app today free. It's how we beat Strong's caps.
- If we monetize, offer one optional Pro tier covering the progression engine, cloud backup and advanced analytics.
- Price it at or below Hevy, with a lifetime option priced for Egypt that we commit to honoring.
- No hard paywall, and no paywall at the end of onboarding.

---

## Sourcing caveats

- **Reddit was never read directly.** Every r/StrongApp count (pause ~15 requests, Live Activity ~12 threads, per-muscle volume "most-upvoted", sticky notes as the top retention reason) comes from an indie competitor's GitHub issues.
- **Review percentages are approximate.** They are keyword matches on App Store RSS feeds. Google Play reviews were not scraped, apart from about 1,600 for Strong. Hevy's ratings are inflated by its in-app review prompts.
- **Many third-party reviews come from competitors:** SensAI, Dr. Muscle, Arvo, GymNote+, Push/Pull, Lift5x5, Boostcamp's own site, and the Alpha and JEFIT blogs. Hevy's timer-bug claims come from Dr. Muscle (Apr 2025) and may be outdated.
- **Sources conflict on these points:**
  - When Strong's inline per-set timer arrived: 6.0 (Feb/Apr 2025) in one source, 6.1 (Jun 2025) in another.
  - Strong's separate warm-up/working rest comes from a 2021 help article that may predate 6.0.
  - Boostcamp's custom builder: free (its own site) vs Pro (BarBend).
  - Whether Alpha's supersets are Pro.
  - Liftoff's free rank limits.
  - Strong's free templates: 2 vs 3, possibly an A/B test.
  - Whether Fitbod gives "3 free workouts" or a hard paywall.
  - RepReturn's Hevy prices, which look wrong.
- **About our app:** the audit read the code and ran the tests on a copy. It doesn't mention previous-value display, supersets or in-session PR flags. Treat these as "not found" until confirmed in the code.