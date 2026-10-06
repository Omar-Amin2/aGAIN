# Hevy UX reference spec

**What this is:** the interaction patterns of Hevy's current app (v3.1.16, 2 Oct 2026), written so an engineer can build them in Flutter. Hevy is our **primary UX reference**. Strong is still the competitor to beat. Section 7 maps every pattern onto our screens and lists the roadmap changes.

**Researched:** 6 Oct 2026. Nothing in the app or the other plan files was changed; this file is the only output.

**Evidence tags used below**

| Tag | Meaning |
|---|---|
| **[seen]** | I looked at an official Hevy screenshot (App Store, Google Play, hevyapp.com or help-center images) |
| **[doc]** | Stated in Hevy's help center or feature pages |
| **[rev]** | From user reviews (App Store sample in §6, or earlier research in `research/*.json`) |
| **[verify]** | From memory or a third party only. Check on a device before building to it |

**Caveats**
- **Screenshot age.** Most official screenshots I could view are 2024–2025 builds; dates shown inside them run to Oct 2025. Hevy rebuilt its chrome in July 2026 (Liquid Glass on iOS, Material 3 on Android, v3.1.5) and redesigned the set row in Aug 2026 (v3.1.10: clearer active/checked states and an RPE colour scale) [S50, S49]. The interaction patterns below survived those releases according to the help center (updated 1–5 Oct 2026). Exact visuals may differ, so don't pixel-match.
- **Help center access.** WebFetch gets a 403 from help.hevyapp.com, so I read all 89 articles through the public Zendesk API (`/api/v2/help_center/en-us/articles.json`), plus their screenshots.
- **YouTube.** 2026 walkthroughs exist [S56], but their transcripts couldn't be retrieved, so nothing here relies on them.
- **Reddit.** Still blocked, as in `research/competitors.json`.

---

## 1. Navigation structure

### 1.1 Tabs (bottom bar, 3 tabs; 4 for coached clients)

| Tab | Icon | Title bar | Contents |
|---|---|---|---|
| **Home** | house | "Home ⌄" dropdown (Home / Discover), search, bell [seen] | Social feed of people you follow, with Discover as the alternative feed. Workout cards show avatar, time ago, title, Time / Volume / Records / Avg bpm, the first 3 exercises as "3 sets Bench Press (Barbell)", "See N more exercises", then like, comment and share. A "Suggested Athletes" carousel and "Invite a friend" [seen S50 screenshots 5 and 10, S41]. |
| **Workout** | dumbbell | "Workout" (a dropdown to switch to **Trainer** for Pro users [doc S34]); a PRO badge for subscribers | "Quick Start" heading, then a full-width grey **+ Start Empty Workout** button. A "Routines" heading with a new-folder icon on the right, then two grey half-width buttons, **New Routine** and **Explore**. Then collapsible folders, e.g. "▾ My Routines (6)", holding routine cards that each have a full-width blue **Start Routine** button [seen S50 screenshot 4; help images S15, S23]. |
| **Coach** | clipboard/person | — | Only for people coached on Hevy Coach [seen in help images S12, S21] |
| **Profile** | person | "Edit Profile" (left), username (centre), share and gear (right) | Avatar with Workouts / Followers / Following counts, bio and link. A "Your profile is 80% finished →" nudge for new users. A weekly chart, "5 hours this week", with a range dropdown ("Last 3 months") and Duration / Volume / Reps chips. A **Dashboard** 2×2 grid of grey buttons: **Statistics, Exercises, Measures, Calendar**. Then "Workouts", your own history as feed cards [seen S12, S21, S19]. |

- Since v3.1.5 (21 Jul 2026) the tab bar uses Liquid Glass on iOS and Material 3 on Android [S50, S49].
- The **Settings** tree hangs off Profile › gear [seen S12]:
  - **Account:** Profile, Account, Manage Subscription, Notifications.
  - **Preferences:** Workouts, Privacy & Social, Units, Language, Apple Health / Health Connect, Integrations.
  - **Settings › Workouts** holds the logging toggles listed in §2.15.

### 1.2 Feed vs workout start
- Home is the **default tab and is the feed**. Training starts from the **Workout** tab, which is one tab away.
- Even a private profile with suggestions hidden keeps the Discover feed on Home; it can't be removed [doc S25]. This is Hevy's most structural complaint (§6).

### 1.3 Ways to start a workout

| Path | Steps |
|---|---|
| Empty workout | Workout › "+ Start Empty Workout": 2 taps, and the timer starts at once [doc S48] |
| Routine | Workout › routine card › "Start Routine" [doc S23] |
| Copy a past workout | Open a workout (yours or a friend's) › ⋯ › "Copy Workout" [doc S8, S24] |
| Save someone's workout as a routine | ⋯ › "Save as Routine" [doc S24] |
| Home-screen widgets | "Quick Access" (start empty, start a routine, log a measurement) and "Routine of the Day" (a routine per weekday) [doc S35] |
| Backfill from the calendar | Tap a past date › "Log a workout" [doc S21] |
| Watch | Start a routine from the watch [S50] |

### 1.4 Where the workout lives
- The live workout is a full-screen "Log Workout" page.
- A **chevron-down** at top left minimises it so you can browse other tabs while it keeps running [seen].
- After minimising, a "workout in progress" bar with Resume and Discard appears above the tab bar [verify].
- Unsaved workouts are the only data kept on the device; everything else lives on Hevy's servers [doc S37].

---

## 2. Active workout screen

### 2.1 Anatomy (phone, top to bottom) [seen S40, S42, S43, help images S1, S7, S9]

```
┌──────────────────────────────────────────────┐
│ ⌄  Log Workout                 ⏱   [Finish]  │  header (title becomes the elapsed time once scrolled)
│ Duration     Volume      Sets       🧍🧍       │  stats row (scrolls away)
│ 1h 15min     6 800 kg    18                  │
├──────────────────────────────────────────────┤
│ (○img)  Bench Press (Barbell)            ⋮   │  name in accent colour = link to exercise detail
│ [Superset]                                   │  coloured tag, only when grouped
│ Routine note text, black…                    │
│ Add notes here…                              │  workout note (placeholder)
│ ⏱ Rest Timer: 1min 30s                       │  accent text button
│ SET  PREVIOUS     ⇔KG   REPS   RPE    ✓      │  11–12 pt grey caps
│  W   40kg × 7     40     8    [RPE]  [✔]     │  completed = whole row tinted green
│  1   62kg × 7     65     8    [RPE]  [✔]     │
│  🏅  62kg × 7     65     8    [RPE]  [✔]     │  PR = medal replaces the set label
│  3   70kg × 6     70     6    [RPE]  [ ]     │  pending = grey placeholder values, zebra stripe
│  D    –           55    6-10  [RPE]  [ ]     │
│            [   + Add Set   ]                 │  grey full-width pill
├──────────────────────────────────────────────┤
│ … next exercise …                            │
│            [ + Add Exercise ]                │  accent, full width
│   [ Settings ]        [ Discard Workout ]    │  grey / red text
├──────────────────────────────────────────────┤
│ ▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬ (progress)           │  rest panel, only while resting
│                   02:20                      │
│   [  −15  ]     [  +15  ]     [  Skip  ]     │
└──────────────────────────────────────────────┘
```

### 2.2 Header [seen]
- Left: **chevron-down** (minimise).
- Title: "Log Workout". Once the list scrolls, the title is replaced by the running duration in the accent colour, e.g. "10min 20s" or "42min 24s".
- Right: a **stopwatch icon** that opens a manual rest timer, then a filled accent **Finish** pill.
- A thin accent progress line runs along the header's bottom edge while a rest timer is running [seen in the rest-timer screenshots].
- **Stats row:** Duration (accent coloured and tappable, see §2.13), Volume and Sets. A tiny front/back body figure at the right appears to show the muscles trained so far [verify].
- Duration format: "34s", "8min 3s", "1h 15min".

### 2.3 Exercise card [seen]
- **No card border or shadow.** Exercises are flat sections on the page background, separated by whitespace. That flatness is what lets 5–7 set rows show at once.
- **Row 1:**
  - a ~36 pt circular line-art thumbnail;
  - the exercise name in **accent colour, semibold**. Tapping it opens exercise detail, with history, charts and how-to, in the middle of the workout [doc S19];
  - **⋮** at the right.
- **Superset tag:** a small filled pill labelled "Superset", in that group's colour (purple in the screenshots), under the name [seen S7].
- **Notes, two kinds** [doc S5, S6]:
  - A **routine note** is shown as plain black text. It appears every time the routine is run, can be edited only by editing the routine, holds clickable links, and stays private.
  - A **workout note** is an inline field with the placeholder "Add notes here…". It is saved with the workout and visible to followers. Next time it shows **greyed out** as a reference you can write over, and then it is discarded.
- **Rest row:** a timer icon plus "Rest Timer: 1min 30s" or "Rest Timer: OFF" as an accent text button [seen]. See §2.12.
- **Column header:** small grey capitals.
  - The weight column shows an equipment glyph plus the unit (⇔ KG / LBS). Tapping it changes the unit for this exercise only [doc S30].
  - Assisted exercises show "−LBS" [seen].

### 2.4 Set table columns by exercise type [doc S17, S19; seen S9, S40]

| Exercise type (8 in total) | Columns |
|---|---|
| Weight & reps | SET · PREVIOUS · KG · REPS · (RPE) · ✓ |
| Bodyweight reps | SET · PREVIOUS · REPS · (RPE) · ✓ |
| Weighted / assisted bodyweight | SET · PREVIOUS · +KG / −KG · REPS · (RPE) · ✓ |
| Duration | SET · PREVIOUS · TIME · ✓ (inline stopwatch when "Inline Timer" is on) |
| Duration & weight, distance & duration, weight & distance | The matching pair of value columns |

- RPE only appears when **Settings › Workouts › RPE Tracking** is on [doc S10].
- Limit: 150 sets per workout or routine, including on Pro [doc S38 set-limit article].

### 2.5 Set row states [seen]

| State | Look |
|---|---|
| Pending | Light zebra striping (white, then a very light grey). Values prefilled from the routine or last time appear as **grey placeholder numbers**, and a rep range shows as "6-10". The ✓ box is a light grey outline. |
| Being edited | The focused field shows a caret. The system numeric keypad opens, and the rest timer, if running, shrinks into a one-line bar above the keypad [seen S40 image 2]. |
| Completed | **The whole row tints light green.** The ✓ becomes a filled green square with a white tick, and the values turn bold black. v3.1.10 redesigned these active and checked states [S50]. |
| PR | The SET cell shows a **gold medal** instead of the number [seen S40, S42] |
| No history | PREVIOUS shows "–" |

### 2.6 PREVIOUS column [doc S3, S4; rev]
- Shows **the same set slot from last time**, e.g. "62kg × 7". When RPE was logged it shows a second line, e.g. "10lbs x 10 @ 8.5 rpe" [seen S9].
- Setting **Previous Workout Values**: "Any workout" or "Same routine". It changes **only** the PREVIOUS column, not the prefilled values [doc S3, S4].
- **Prefill:** a routine's values (weight and reps) fill the inputs. They update after each workout unless the user turns off "Update Routine Values" on the save screen, or the exercise uses a rep range [doc S4].
- Adding an exercise you've done before to an empty workout prefills **last time's set count, weights and reps** [doc S48].
- Tapping a PREVIOUS cell copies its value into that row [rev: `research/competitors.json`] [verify].

### 2.7 Set types (tap the set number) [seen S1; doc S1]
- Tapping the **SET cell** on any row opens a bottom sheet titled **"Select Set Type"** with these rows, each with a (?) help icon:
  - `W` Warm Up Set (amber letter);
  - `1` Normal Set;
  - `F` Failure Set (red letter);
  - `D` Drop Set (blue letter);
  - `✕` **Remove Set** (red). This is a second way to delete a set besides swiping.
- **Numbering:** only normal sets get numbers. W, D and F rows show their letter instead, e.g. W W 1 2 3 F, or 1 2 3 D D [seen S42, S43].
- **Rules:**
  - A rest timer does **not** start when the next set is a drop set [doc S1].
  - Reps can't be 0; log the last full rep of a failure set [doc S1].
  - A setting chooses whether warm-ups count toward sets, volume and PRs. Changing it recalculates history [doc S10, S46].
- **Warm-up calculator** (Pro): ⋮ › "Add Warm Up Sets". Enter the working weight and it inserts percentage sets (default 40%×5, 60%×5, 80%×3), rounded to your plates or dumbbells [doc S28; defaults per `competitors.json`].

### 2.8 The checkmark [doc S39, S12; seen]
- Tap ✓ on **any** row, in any order. That one tap:
  - marks the row done;
  - commits the placeholder values as actual values;
  - plays the set-complete sound (it has its own volume setting);
  - **starts that exercise's rest timer**;
  - runs the PR check, which shows a toast if this is a record (§2.14).
- When the prefill is right, a set costs **1 tap**. Changing a value means tapping the field, typing on the keypad, then ✓.
- **Smart Superset Scrolling:** after ✓, the list scrolls to the next exercise in the superset and cycles back to the first [doc S7].
- Unchecking reverts a row to pending [verify].

### 2.9 Adding and removing sets [doc S31; seen]
- **"+ Add Set":** a grey pill under each table.
- **Swipe left** on a row reveals a red **Delete** [doc S31].
- The set-type sheet also has **Remove Set**.

### 2.10 Exercise ⋮ menu [seen S7 and S15 images]
- A bottom sheet with: **Reorder Exercises**, **Replace Exercise**, **Add To Superset**, **Add Warm Up Sets** (only when the calculator is on) and **Remove Exercise** (red).
- Grouped exercises also get **Remove From Superset**. Bodyweight exercises get **Update Bodyweight** [doc S38 bodyweight article].
- Reorder Exercises opens a compact list of exercise names with drag handles [verify].

### 2.11 Supersets [seen S7; doc S7, S15]
- ⋮ › Add To Superset opens a sheet, "Superset · Superset <X> with…", listing the other exercises. Tap one to pair them.
- To build circuits, repeat and tap any existing member. Each group gets **its own colour**: a pill on the card and a coloured left bar in the picker sheet.
- Each exercise keeps **its own rest**. Set 0 on A and 90 s on B to rest only after the pair [doc S7; `competitors.json`].
- The superset list sheet keeps the source order. There is no special superset layout; members stay as separate cards.

### 2.12 Rest timer [seen S40 images; doc S2, S10, S26]
- **Per exercise:**
  - Tap "Rest Timer" on the card. A bottom sheet titled **"Rest Timer"**, with the exercise name as subtitle and a sliders icon, opens a **wheel picker in 15 s steps** (2min 0s, 2min 15s, 2min 30s…). Then tap **Done**.
  - The range runs from Off through 5 s to 5 min [doc S2, S40].
  - It is set in the routine or during the workout.
- **Default rest timer:** Settings › Workouts. It applies only to **newly added** exercises, never retroactively [doc S2, S10].
- **Auto-start** on ✓, except when the next set is a drop set [doc S1].
- **Running panel:**
  - docked to the bottom above the home indicator, with the list scrolling under it;
  - a thin accent progress bar along its top edge;
  - large tabular numerals, "02:20" (~40 pt);
  - three equal buttons: **−15** and **+15** in grey, **Skip** in filled accent [seen].
  - A matching thin progress line runs under the header.
- **With the keypad open**, it collapses to a single row above the keyboard: `−15 · 02:11 · +15 · Skip · ⌨↓` [seen S40 image 2]. Older screenshots show the same one-row form at the bottom even without the keypad, so it may now be the only form [verify].
- **Manual timer:** the header stopwatch icon.
- **At zero:**
  - the timer sound plays (5 sounds; volume off / low / normal / high), along with a notification and vibration [doc S10, S36];
  - a separate "Rest Timer" notification toggle exists [doc S36].
- **Lock screen (free):** the iOS Live Activity / Dynamic Island and the Android notification show:
  - the current exercise, set progress, prescribed weight × reps and elapsed time;
  - the countdown with ±15 and Skip;
  - a button to **complete the next set** without unlocking [doc S26].
- Gaps:
  - **No per-set rest**, no warm-up rest and no rest-before-next-exercise [doc S2; `competitors.json`].
  - In 2026 Trainer mode ignored the user's default rest (one review) [rev].

### 2.13 Duration and pause [seen S9; doc S9]
- Tapping the Duration value opens a **"Duration"** sheet: Duration, Start time and an accent **Pause Workout Timer** button, which becomes **Resume Workout Timer**.
- The phone app can pause; the watch can't [doc S9].
- Duration and start time can also be edited on the save screen and on a past workout.
- There is **no automatic idle detection**: a forgotten Finish leaves a 24-hour workout to fix by hand [rev].

### 2.14 Live PR [seen S42; doc S12, S13, S14]
- On ✓, if the set is a **personal record**, a **pill toast slides down from the top**, over the header. It shows the thumbnail, the exercise name and the record in gold, e.g. "Best 1RM - 112.36 kg".
- The PR sound plays (it has its own volume setting), and the row's SET cell becomes a medal.
- **PR kinds per exercise type** [doc S13]:
  - Weight & reps: Heaviest Weight, Best 1RM, Best Set Volume, Best Session Volume.
  - Bodyweight: Best Set (most reps), Most Session Reps.
  - Assisted: reps only, so less assistance doesn't count. Users complain about this [rev].
  - Duration: Best/Longest Time.
  - Cardio: Longest Distance, Longest Time.
- **Set Records** (heaviest weight for each rep count) are tracked in a table but **don't fire the live toast or a medal** [doc S14]. That keeps the toast rare and meaningful.
- e1RM uses a published rep-percentage table: 1 rep = 100%, 5 = 89%, 10 = 75%, 20 = 60%, 30 or more = 50% [doc S32].

### 2.15 In-workout settings [seen S7 image; doc S10, S46]
The list's bottom "Settings" button opens **Workout Settings** directly, with the same toggles as Profile › Settings › Workouts:

| Setting | What it does |
|---|---|
| Sounds | Timer sound plus timer, check-set and PR volumes |
| Default Rest Timer | Rest for newly added exercises (§2.12) |
| First Day of the Week | Calendar week start |
| Previous Workout Values | Any workout or Same routine (§2.6) |
| Warm-up Calculator | Pro |
| Warm-up Sets | Count them in stats |
| **Keep Awake During Workout** | Screen stays on |
| Plate Calculator | Adds a "Calculator" button above the keyboard on barbell lifts, with custom bars and plates [doc S27] |
| RPE Tracking | Adds the RPE column |
| Smart Superset Scrolling | §2.8 |
| Inline Timer | Stopwatch for duration exercises |
| Live Personal Record Notification | The §2.14 toast, with its own volume |

### 2.16 RPE input [doc S29; S50]
- Tap a row's grey **RPE** chip to open **"Log Set RPE"**: values 6–10 including half steps, each with a short reps-in-reserve description, then Done.
- There is no RIR mode; the descriptions stand in for it [doc S29].
- v3.1.10 added an **RPE colour scale** [S50].

### 2.17 Finish flow [seen S41 images; doc S4, S11, S9]
1. **Finish** opens the **"Save Workout"** page (← and a blue **Save**), with these fields:
   - Title field with a clear ✕.
   - Duration (accent; tap for a wheel), Volume, Sets.
   - **When** (accent date and time; tap for a day / hour / minute wheel).
   - Dashed **"Add a photo / video"** tile: up to 3 photos, or 2 photos and 1 video.
   - **Description** (placeholder asks how the workout went; @-mentions allowed).
   - **Visibility** › Everyone / Private.
   - **Routine Settings** › "Routine Tracking Settings", with two toggles [seen]:
     - *Track workout as "<routine>"*;
     - *Update Routine Values*: **on by default**. Today's inputs, rest timers and superset changes overwrite the routine. Rep-range exercises are exempt [doc S4].
   - **Sync With** › Apple Health / Strava.
   - **Discard Workout** (red text).
   - Since 3.1.12 (Sep 2026), "send to ChatGPT & Claude" [S50].
2. If you **reordered, added or removed exercises or sets**, a choice appears: **Update Routine** or **Keep Original Routine**. Weight and rep edits never trigger it; they follow the toggle above [doc S11].
3. **Save** opens the **celebration page** [seen S41]:
   - "Nice work!" with a party icon, and the ordinal "This is your 472nd workout";
   - **horizontally swipeable cards with page dots**: each new PR (medal, value, exercise, record type, Hevy branding and username), 7-day consistency, an overview (duration, exercises, sets, volume), a muscle diagram, and a fun volume comparison;
   - a **share row**: background toggle (dark / light / transparent), Stories, More, Workout Link, Copy Text;
   - **confetti**, and a full-width **Done**.
   - The weekly **streak ordinal** appears on the first workout of a week [doc S21].

### 2.18 Discard [seen]
- Shown in two places: at the **bottom of the exercise list** (grey button, red text) and at the bottom of the Save page.
- Discard is never in the header, so it can't be hit by accident while logging.
- A confirmation dialog follows [verify].

### 2.19 Input
- Weight and reps use the **system numeric keypad**. Barbell lifts get the plate "Calculator" button above it [doc S27].
- There is no custom Next key; a 2025 complaint asked for one [rev: `competitors.json`]. Strong's custom keypad, with Next, ± steppers and an RPE key, is the stronger design here [`competitors.json`].
- **Reversal worth learning from:** Hevy changed duration input to a wheel, then put it back as a text input after complaints (v3.0.15, Jun 2026) [S50].
- Autocorrect is disabled in note fields, which a heavy note-taker disliked [rev].

---

## 3. Routines, folders, Explore, exercise picker

### 3.1 Routine list and folders [seen S15, S23, S50; doc S15, S45]
- **Folders:**
  - Created with the folder icon on the "Routines" heading. A dialog, "Create New Folder", has a name field, Save and Cancel.
  - Folders are **collapsible sections**: "▾ Push Pull Legs Program (1) ⋯", plus a default "My Routines".
  - Folder ⋯: share, reorder folders (drag), rename, add routine, delete.
  - **Long-press a routine and drag it** into another folder.
  - An empty folder shows a dashed **"+ Add new routine"** tile.
- **Routine card:**
  - bold title, ⋯ (Share, Duplicate, Edit, Delete [doc S45, S31]);
  - **two grey lines listing the exercise names, separated by commas and ellipsised**;
  - a **full-width accent "Start Routine"** button.
- Tapping the card opens routine detail, with "Edit Routine" next to the Exercises heading and in ⋯ [doc S5].
- Free tier: 4 routines. Pro: unlimited [doc S38].

### 3.2 Routine builder [doc S44, S15, S5]
- Opened with "New Routine". It has a title, "+ Add exercise", and the **same exercise card as the logger** without the ✓ column: notes (routine notes), Rest Timer row, set table, set types, ⋮ menu, supersets.
- **Rep range:** tap the **REPS** column header and choose "Rep Range" to enter e.g. 8–12. Ranges also travel with shared routines [doc S44, S24].
- **Unit per exercise:** tap the KG/LBS header [doc S44].
- **Duration targets:** tap "–" and type [doc S44].
- Shared routines carry exercises and rep ranges but **not your weights**. Recipients get their own previous values [doc S24].

### 3.3 Explore (routine and program library) [doc S16]
- Workout › Explore.
- **Programs:** 26, filterable by **Level, Goal and Equipment**. The top 3 show first, with "Show all 26 programs".
- **Routine categories:** At home, Travel, Dumbbells only, Band, Cardio & HIIT, Gym, Bodyweight.
- **Save Program** creates a **folder** holding all of the program's routines. **Save Routine** saves one routine.
- Saved items are fully editable.
- Blog posts link to saveable routines.

### 3.4 Exercise picker ("Add Exercise") [seen S50 screenshot 9, S19 image; doc S17]
- **Top bar:** Cancel · "Add Exercise" · **Create**.
- **Search field:** "Search Exercise".
- **Two filter buttons side by side: "All Equipment" and "All Muscles".** Each opens a list; once chosen, the button fills with the accent colour and gains a ✕ to clear [seen].
- **"Recent Exercises" first**, then "All Exercises" A–Z [seen in the Exercises screen; the picker probably matches, verify].
- **Row:**
  - a circular illustration;
  - the name, with equipment in parentheses as in "Bench Press (Dumbbell)";
  - the primary muscle in grey;
  - a chevron;
  - a dark **"Custom"** badge for user exercises.
- Several exercises can be added in one go [doc S17]. The exact selection UI and button label are [verify].

### 3.5 Custom exercise [seen S18; doc S17, S18]
- **"Create Exercise"** page (← and a blue **Save**) with these fields:
  - a round **Add Asset** (photo, video or GIF);
  - Exercise Name;
  - **Equipment** › Select;
  - **Primary Muscle Group** › Select;
  - **Other Muscles** › Select (optional);
  - **Exercise Type** › Select.
- The type **can't be edited later**. "Duplicate Exercise" copies a library exercise with fresh data and lets you change its type.
- Free tier: 7 custom exercises.

---

## 4. Exercise detail, statistics, calendar, measurements

### 4.1 Exercise detail [seen S50 screenshots 2 and 3; doc S19]
- **Tabs:** **Summary | History | How to | Leaderboard**. Header: share and ⋮ (Edit, Duplicate, Select Units).
- **Summary tab:**
  - a looping animation with the worked muscles highlighted in red, and a pause button;
  - the name and "Primary: Quadriceps";
  - **headline value plus date** in accent, e.g. "80 kg  Jan 31";
  - range dropdown: **Last 3 months / Year / All time**. Free users only get 3 months;
  - a line chart with dots;
  - **metric chips** under it:
    - weight exercises: Heaviest Weight · One Rep Max · Best Set Volume · Session Volume · Total Reps;
    - bodyweight: Most Reps (Set) · Session Reps;
    - duration: Best Time;
    - cardio: Best Pace · Longest Distance · Longest Time;
  - **Personal Records** list with a medal icon and a (?) explainer;
  - a collapsible **Set Records** table (heaviest weight for each rep count);
  - **Strength Level** (Beginner / Intermediate / Advanced / Elite against the same bodyweight, age and sex) for selected lifts.
- **History tab:** every workout containing the exercise, with date and sets. Tap one to open that workout.
- **How to tab:** the animation plus step-by-step setup and execution.
- The page opens from the picker, the library, a workout card, or **mid-workout by tapping the name**.

### 4.2 Profile chart and dashboard [seen S12, S21]
- A bar chart per week, with **Duration / Volume / Reps** chips and a range dropdown.
- **Dashboard:** 4 grey buttons, Statistics, Exercises, Measures and Calendar, then your workout list.

### 4.3 Statistics [doc S20, S47]
- **Last 7 days body graph:** workout count plus a body heat map.
- **Set count per muscle group:** Pro. Two dropdowns choose the period (30 days, 3 months, year, all) and granularity (week, month).
- **Muscle distribution (chart):** compares this period (blue) with the previous one (grey), plus workouts, duration, volume and sets. It appears to be a radar chart [verify].
- **Muscle distribution (body):** weekly sets drawn on a body diagram.
- **Main exercises:** your most-logged exercises, with counts.
- **Leaderboard exercises:** against people you follow.
- **Monthly report:** the last completed month only. Bar comparison, totals, PRs, a mini calendar, muscle distribution and top exercises.

### 4.4 Calendar and streak [seen S21; doc S21]
- Profile › Calendar. **Two stat cards** sit at the top:
  - 🔥 "231 weeks · Streak": consecutive weeks with at least 1 workout;
  - 🌙 "0 days · Rest": days since the last workout.
- **Months scroll vertically.** Workout days are **filled accent circles** and today is accent-coloured text.
- Tap a workout day to open it. Tap today or a past day to get "+" / **Log a workout** for that date.
- A sliders icon sets the first day of the week. The calendar **can't plan future workouts** [doc S21].

### 4.5 Measures [seen S50 screenshot 6; doc S22]
- Profile › Measures › "Measurements" (+ at top right):
  - a **Progress Pictures** strip with date captions and "See All";
  - a **Body Weight (kg)** line chart, with metric chips under it (Bodyweight · Bodyfat % · Chest · …);
  - a **History** list of date and value, with a camera icon when a photo is attached.
- **New entry:** + opens a form with a date scroll, measurements and "Add Picture" (camera or gallery).
- The in-app camera offers an **"Overlay" of your last progress photo** for alignment. One photo per day, and photos are private. Tapping a photo offers compare, edit, replace or delete [doc S22].
- Free: weight and waist only. Pro adds body fat, neck, shoulders, chest, biceps, forearms, abdomen, hips, thighs and calves.

---

## 5. Visual language

| Aspect | Hevy (observed in screenshots; sizes estimated) |
|---|---|
| **Density** | Flat sections, no card borders and minimal shadows. Set rows are about 44–48 pt; with the stats row scrolled away, about 6–8 rows plus a card header fit on a 6.1-inch phone. Secondary actions are grey-filled pills rather than outlined buttons. |
| **Typography** | System sans (iOS look), hierarchy by weight and colour more than size. Section headings ("Quick Start", "Routines") ~20 pt bold. Exercise names ~16–17 pt semibold accent. Set values ~16–17 pt, semibold black when done and regular grey as placeholders. Column headers ~11–12 pt grey caps. Stat labels ~12 pt grey over ~16 pt values. Rest countdown ~40 pt tabular. Screen titles ~17 pt centred. |
| **Colour roles** | **One saturated blue accent** for primary buttons (Finish, Start Routine, Add Exercise, Skip, Save), links (exercise names, Rest Timer row, Edit Profile, Create, See All), selected chips, charts, active tab and calendar dots. Neutral greys for secondary buttons. **Light green** row tint and **green** check for completed sets. Set letters: **amber W, blue D, red F**. **Gold** medals for PRs. **Red** only for destructive text (Discard Workout, Remove Exercise, Remove Set). Each superset group has its own colour. |
| **Dark / light** | Light: white page, light-grey fills. Dark: **true black** page with dark-grey fills, the same accent, and green rows kept [seen S50 screenshot 10]. Dark mode was polished in May 2026 (v3.0.13) [S50]. |
| **Iconography** | Thin outline icons (SF-Symbol-like; Material on Android after Jul 2026). Exercise thumbnails are line-art illustrations in circles. Anatomy art highlights muscles in red. Medal, flame and moon glyphs for records, streak and rest. |
| **Motion, haptics, sound** | Set-check sound; PR sound; 5 timer sounds, each with its own volume. "More haptic feedback" was added in May 2026 (v3.0.13). PR toast slides from the top; confetti on the summary. July 2026 brought "refined flows and animations" with native navigation [S49, S50]. Reviewers single out the PR sound and vibration as motivating [rev]. |
| **Empty states** | Empty workout: dumbbell glyph, "Get started", "Add an exercise to start your workout" and an accent Add Exercise [seen S7]. Empty folder: dashed "+ Add new routine" tile [seen S15]. No history: "–" in PREVIOUS. First measurement: Add Measurements / Add Progress Photo [doc S22]. New profile: "Your profile is 80% finished →" [seen]. |
| **Onboarding** | **An account is required**: email or username with a password, Google, or Apple [doc S33]. A 1-star review objected to remembering a username [rev]. No forced assessment or paywall; reviewers report logging a first set in about 90 s [`competitors.json`]. The Pro Trainer has its own setup: level, goal, equipment, days, duration, priority muscle, and in 2026 injuries and split [doc S34, S50]. |

---

## 6. What users praise and what they complain about

### 6.1 Sample
- **2,000 most-recent App Store reviews:** 500 each from US, GB, CA and AU, dated **23 Jun – 4 Oct 2026**, all v3.1.x, pulled from Apple's public review feed [S52].
- 1,835 are 5★ (92%), 138 are 4★, and 27 are 3★ or below. Hevy's in-app review prompt inflates the rating, so the 4★ "I wish…" reviews and the low ratings carry most of the signal.
- Keyword counts are regex hits and only rough.
- Older themes come from `research/competitors.json` and `research/sentiment.json`, which also cover Reddit-adjacent sources and HN.

### 6.2 Praised: copy these

| # | Theme | Evidence |
|---|---|---|
| P1 | **Simple, clean and fast core loop**: open, Start Routine, ✓ sets | "simple/easy/intuitive/clean" in 649 of 2,000 reviews (32%). Several mention "1 tap recording". |
| P2 | **It remembers last time**: PREVIOUS on every row and prefilled values make progressive overload obvious | 72 explicit mentions, and the main reason people give for leaving paper logs |
| P3 | **Automatic rest timer** that starts on ✓, with per-exercise times, a ping in headphones, and the next set's weight on the lock screen | Many mentions; Live Activity praised (EN and ES reviews) |
| P4 | **Small rewards**: gold medal per PR, PR sound and vibration, "This is your Nth workout", monthly report, total weight lifted | Medal or badge in 15 reviews; reviewers describe it as a small hit of dopamine |
| P5 | **Charts, muscle diagram and calendar** showing consistency | charts/stats/progress in 473 reviews (24%) |
| P6 | **Exercise demos** (animation plus how-to) for beginners | Repeated in beginner reviews |
| P7 | **Free without ads or nagging** (mostly) | free / no ads in 364 reviews (18%) |
| P8 | **Friends and accountability**, for those who want it | social / friends in 253 reviews (13%) |

### 6.3 Complained about: avoid these

| # | Complaint | Our position |
|---|---|---|
| C1 | **Free caps**: 4 routines (about 48 reviews), 7 custom exercises, 3 months of charts | Everything free (roadmap §5) |
| C2 | **Sync and data loss**: watch live sync breaks, Apple Health must be reconnected weekly, workouts vanish after sync | Offline-first local database; Firebase sync (P9) must never be required to log or to keep data |
| C3 | **The social layer can't be removed.** Discover stays; opting out leaves "two feeds of your own workouts". Some call it "Strava for lifting" with too many taps for basic logging [rev, doc S25] | No feed at all |
| C4 | **Forgotten Finish**: the workout runs 24 h and the duration has to be fixed by hand | P3 `SessionClock` excludes gaps over 30 min automatically |
| C5 | **Notes**: routine notes can't be edited mid-workout (you have to exit to the routine), people want notes that stick to every exercise, autocorrect is off | Our exercise-level notes already persist; editable in-session in §7.3 H12 |
| C6 | **Rest timer**: after setting a timer you have to scroll back to your exercise, Trainer ignores the default, the timer holds a Bluetooth hearing-aid audio channel open for the whole rest; older reports of muted or stuck timers | Modal sheet keeps the scroll position; one resolver; alert-only audio (§7.3) |
| C7 | **Missing exercises** and variations; machines that use pin levels | 876-row library plus custom exercises (P6) |
| C8 | **Assisted-exercise PRs** ignore less assistance | Our P3 `pr_service` should treat assisted load as bodyweight − assist (P8) |
| C9 | **Effort**: RPE doesn't carry over, and there is no RIR | P3 effort scales (RPE / RIR / simple); PREVIOUS shows "@8" |
| C10 | **"Show Best next to Previous"**, because last time isn't always your best | §7.3 H4 |
| C11 | **Add Exercise only at the bottom** of a long workout | §7.3 H11 |
| C12 | Account and username friction, battery drain, an opaque 1RM formula (now published), a 70-year-old finding navigation complicated | Guest-first; 1 Hz timer rebuilds; "Why?" sheets; P5 Beginner presets |

### 6.4 Lessons from reversals
- **Hevy:** the duration **wheel went back to a text input** after complaints (v3.0.15). Wheels are fine for short lists like rest in 15 s steps, and bad for open numeric entry.
- **Strong 6.0:** inline rest rows **between every set** were fat-fingered while typing reps and cluttered the table; Strong later added a "simple timer" mode [`competitors.json`]. **Keep rest out of the set table.**
- **Hevy:** "Update Routine Values" is **on by default**, so a light deload day silently rewrites the routine. Our explicit change-set, with derived changes off by default, is the safer pattern.

---

## 7. Apply to our app

### 7.1 Principle: their grammar, our identity
- **Adopt Hevy's interaction grammar:** flat dense set table, tap the set number for its type, ✓ to log, rest panel docked at the bottom, toast PRs, Duration sheet, tabs on exercise detail, two-filter picker, folders.
- **Keep our identity:**
  - glass for **chrome only**: header, nav bar, rest and set dock, sheets;
  - the plate visual (`BarbellLoadout`);
  - the Competition palette.
- **Set tables render on solid surfaces**, which P2 #1 already plans ("session cards render solid").
- Map Hevy's colour roles onto our tokens. `lib/theme/app_palette.dart` already has `PlateColors` (IWF plate colours), which gives the set letters a meaning lifters already know:

  | Hevy role | Our token |
  |---|---|
  | Blue accent (links, Start, chips, charts) | `p.accent`; primary CTAs keep `p.primary` |
  | Green done tint and check | `p.success` (`PlateColors.green`) at ~16–20% alpha for the row, solid for the check |
  | Gold PR medal | `PlateColors.yellow` (15 kg plate), contrast-checked on both palettes |
  | W / D / F letters | `PlateColors.yellow` / `PlateColors.blue` / `p.danger` (`PlateColors.red`), always paired with the letter |
  | Red destructive text | `p.danger` |

  In the Competition palette `p.primary` is also `PlateColors.red`. Keep **one** red fill per screen, the set dock's Log button, and make header Finish tonal. That fixes the "three red CTAs" finding in `uxLog.json`.

### 7.2 Screen mapping

| Hevy pattern | Our file today | Roadmap home | Action |
|---|---|---|---|
| Workout tab (Quick Start, routines with Start, folders) | `home_screen.dart` (`_QuickStartCard` :204, Freeform / All routines buttons :122–133), `routines_screen.dart` (play icon per card, :130) | P2 #4, #10 | H14, H15 |
| Log Workout header and stats row | `active_session_screen.dart` `_Header` (:193), `_ElapsedText` | P3 #6 | H11, H12 |
| Exercise card and set table | `_SessionExerciseCard` (:461), `_LoggedSetRow` (:770), `_Stepper` (:843), `_RpeChip` (:909) | P3 #2, #3, #4 → `lib/widgets/session/{set_table, draft_panel, effort_row, pr_chip}.dart` | H1–H5 |
| Set-type sheet | none | P3 #4 | H2 (new `lib/widgets/session/set_type_sheet.dart`) |
| Live PR toast and medal | none (snackbar on finish only, :108) | P3 #5 | H6 (new `lib/widgets/session/pr_toast.dart`) |
| Rest panel | `_RestTimerPanel` (:281) pinned under the header; `_RestChip` (:940) | P4 §3.9 → `lib/widgets/rest_timer_bar.dart` | H7, H8, H9 |
| ⋮ exercise menu, reorder, replace | Remove (×) only when no sets (:621) | P5 "Switch exercise"; P7 supersets | H10 |
| Bottom of list: Add exercise / Settings / Discard | `_ExerciseList` (:416) has "Add exercise" only; discard sits in the X sheet (`_onBack`, :112–141) | P3 | H11 |
| Save page and celebration | snackbar "Workout saved" (:108) | P3 #7, #8 → `workout_summary_screen.dart` | H13 |
| Routine builder (same card as logger) | `routine_builder_screen.dart` `_ExerciseTargetCard` (:384), `_NumberField` (:526) | P4 §3.8, P5 | H16 |
| Exercise picker | `exercise_library_screen.dart` (one muscle chip row :107–117, pick mode :155–194) | P2 #5 → `exercise_library_view.dart` | H17 |
| Exercise detail tabs | `lib/widgets/exercise_details_sheet.dart` (a sheet) | P2 #13; P8 records | H18 |
| Calendar and streak | `history_screen.dart` (day / week / month grouping) | P2 #9; P6 week start | H19 |
| Statistics | `trends_screen.dart` (Overview / Lifts / Goals) | P2 #8; P8 muscle map | H20 |
| Measures and photos | none; P2 #12 progress photos | P2 #12; P8 measurements | H21 |
| Workout settings | `settings_screen.dart` | P4 §3.12 "Rest timer" section | H22 |
| Onboarding and account | `welcome_screen.dart`, `auth_screen.dart` | P1 guest-first; P5 §4.5 | Keep ours (§7.4) |
| Tabs | `main_shell.dart`: Home / Routines / History / Trends | P2 #7 | Keep 4 tabs, with no feed (§7.4) |

### 7.3 Roadmap changes (adopt Hevy's proven pattern)

Each item gives the change, the evidence, the files and phase, and how to test it. None needs a migration unless stated.

**H1. One set table, and ✓ on any pending row logs it.** P3 #2, [min]
- **Change:** P3 currently says only Log, or ✓ on the current row, logs a set. Instead:
  - ✓ on **any pending row** logs that row's displayed values in 1 tap and moves focus to the next pending row. This is Hevy's core loop (P1, §2.8).
  - Tapping a value cell makes that row current and loads it into the steppers. This is already in P3.
- **Steppers move into a bottom "set dock".** The dock holds `[− 60 kg +] [− 8 reps +] [✓ Log set 3]` for the focused row and is docked above the safe area. It acts as our replacement for Hevy's keypad.
  - It keeps our 2-tap ±2.5 advantage (Hevy needs a keypad for any change).
  - It satisfies P3's "Log button stays in place" acceptance by construction.
  - It frees the card to be a dense table like Hevy's.
  - The rest panel overlays the dock's top edge while running (H7).
- **Freeform and added exercises:** pre-allocate **last time's set count** for that exercise, as Hevy does [doc S48], instead of "logged sets plus one". Fall back to 3 rows.
- **Keep from P3:** a logged ✓ is **not** a toggle; P3's double-tap safety is better than Hevy's uncheck. Add an "Undo" action to the post-log feedback instead.
- **Files:** `lib/widgets/session/set_table.dart`, `draft_panel.dart` (becomes `set_dock.dart`), `active_session_controller.dart` (`logSlot(slotId)`).
- **Tests:**
  - ✓ on row 3 while row 2 is pending logs row 3 only;
  - `getTopLeft(Log)` is unchanged after 3 sets;
  - layout budget per §7.6.

**H2. Tap the SET cell for a "Set type" sheet, on any row, logged or not.** P3 #4
- **Change:** replace P3's inline `ChoiceChip` row, which costs vertical space and works only on the current row, with a modal bottom sheet. Hevy's layout [seen S1]:

  ```
  Set type
  W  Warm-up        (?)
  1  Normal         (?)
  F  Failure        (?)
  D  Drop set       (?)
  ✕  Remove set     (red)
  ```

  - (?) opens a one-line explanation (reuse `lib/data/rpe_guide.dart` style data).
  - Logged rows change type in place, and `pr_service` recomputes. That replaces P3's "logged rows change type in the edit sheet".
- **Beginners** (`setTypePicker` off): the sheet shows only Warm-up / Normal / Remove set.
- **Semantics:** the SET cell is a 48×48 dp button labelled "Set 2, normal. Change set type". The sheet rows are radios.
- **Files:** new `lib/widgets/session/set_type_sheet.dart`.
- **Test:** changing a logged set to warm-up removes it from volume, PRs and the target badge.

**H3. Set labels and numbering as Hevy shows them.**
- **Label rule:** W, D and F show their letter in their plate colour (§7.1); Normal rows show an ordinal that **counts normal sets only** (W W 1 2 3 F) [seen].
- **Internal index:** the working-set index `k` from roadmap §3.2 (normal plus failure) stays as it is. Copy that references a set uses "next set" when the next row isn't Normal, so we never print a number the table doesn't show.
- **PR row:** the SET cell shows a medal glyph (`Icons.military_tech_rounded` in `PlateColors.yellow`), and semantics read "Set 1, personal record".
- **Rest wording:** the rest chip's "set 3" wording in P4 §3.9 follows the label rule.

**H4. PREVIOUS cell content.** P3 #1, #2
- **Format:** `62.5 × 8`, plus `@8` when effort was logged (Hevy shows RPE in PREVIOUS [seen S9]). Show "–" when there is no history.
- **Interaction:**
  - Tap PREVIOUS to copy it into that row's draft (the Strong and Hevy pattern).
  - **Long-press** shows a tooltip, "Best: 65 × 8 (12 Mar)". This answers review C10 without a new column. The data comes from `pr_service` rep-max.
- **Visual:** PREVIOUS is `textSecondary`, never `textTertiary`. Hevy's light grey fails contrast in the gym, and P3's contrast test covers this.
- **Keep:** our automatic routine-first scope with global fallback is better than Hevy's manual "Any / Same routine" setting (§7.4).

**H5. Row states.** P3 #2
- **Pending:** zebra stripes from two solid shades of `p.base` (add one `rowAlt` token per palette), with placeholder values in `textSecondary` and regular weight.
- **Current** (focused, loaded into the dock): an accent left bar 3 dp wide and values in `textPrimary`.
- **Done:** `p.success` tint at ~18% alpha, bold values, and a filled check.
- **PR:** done plus the medal (H3).
- Row height is **48 dp** (Hevy is ~44–48 pt). Text scale up to 2.0 wraps PREVIOUS onto two lines instead of overflowing.
- Swipe-to-delete with an Undo snackbar stays as in P3.

**H6. PR feedback is an overlay toast, not inline content.** P3 #5
- **Change:** P3 rejected a banner "because of the vertical budget". Hevy's answer is a **top overlay toast** that takes no layout space [seen S42].
  - A glass pill under the status bar for 2.5 s: thumbnail, exercise, "New best e1RM · 112.4 kg" in `PlateColors.yellow`.
  - Built with `OverlayEntry` + `SlideTransition`; respects `MediaQuery.disableAnimations`.
  - Plus `heavyImpact` and `SemanticsService.announce`, as P3 already plans.
- **Change the PR kinds that toast:** follow Hevy's split [doc S14].
  - **Toast and medal** for headline records only: heaviest weight, best e1RM, best set volume, and reps at bodyweight.
  - **Rep-max records** (r = 1–20) are recorded quietly in the "Set records" table (H18). Otherwise almost every new rep count fires a toast and the reward stops meaning anything.
- **Tests:** a rep-max-only record shows no toast; the toast never shifts `getTopLeft(Log)`.

**H7. The rest panel exists only while resting.** P4 §3.9 "Rest bar", [min]
- **Change:** P4 plans an always-present 64 dp bar with an **idle** state ("Next rest 3:00 · after Bench set 3 [Start]"). Hevy shows **nothing while idle**:
  - the configured rest lives on the card (H9);
  - manual start is the header stopwatch icon [seen].
- Adopt that, which returns 64 dp to the set table. The states then become:

  | State | Content |
  |---|---|
  | idle | **no panel**; header ⏱ icon starts the focus exercise's rest (`previewRest(focus)`) |
  | running | glass panel docked above the set dock: 3 dp accent progress line on top edge, `numeral(40)` countdown, "Next: Bench · set 3 · 8 × 60 kg", [−15] [+15] [Skip]; "Keep 1:45" after an adjust (P4 keeps this) |
  | overtime | as P4 ("Go · +0:12", [Done]) |
  | workout done | as P4 ("All sets done" + tonal [Finish]) |
  | timers off | header ⏱ only; manual start uses `RestLimits.fallback` |

- **Compact form:** a one-line version (`−15 · 02:11 · +15 · Skip`) is used when the text keyboard is open (notes) or when the user chooses "Compact rest bar". This is Hevy's keyboard-accessory form [seen S40].
- **Layout:** a 2 dp accent progress line also runs along the header's bottom edge while running, so the countdown is visible when the panel is compact or scrolled.
- **Rules carried over from P4:**
  - **no layout shift**: the panel is a `Stack` overlay, and the list's bottom padding = dock height + panel height while it is visible;
  - 48 dp buttons;
  - 1 Hz rebuilds.
- **Tests:** replace "idle names the focus exercise" with "idle shows no panel, and the header ⏱ starts `previewRest(focus)`".

**H8. Drop-set look-ahead in the resolver.** P4 §3.6
- **Add a rule:** when the **next pre-allocated row is a Drop set**, logging the current set starts **no** rest. Hevy's documented behaviour [doc S1].
- Our rule 4 then applies after the drop set is logged.
- **Test:** Bench 3 followed by a ghost Drop row starts no timer; logging the drop starts the 3:00 restart.

**H9. The card's rest row reads like Hevy's, but edits our per-set plan.** P4 §3.9
- **Change:** Hevy's "⏱ Rest Timer: 1min 30s" accent text button under the notes [seen] = our card chip. Copy:
  - "Rest 2:00", "Rest 2:00 · 2 custom" or "Rest off" while idle;
  - "Rest 3:00 · next set" when a custom value applies next.
- **Sheet:** tapping it opens P4's rest sheet. Keep **stepper + presets**, not Hevy's wheel. The sheet must restore the list's scroll offset on close (review C6).
- **Beginners** (`restControls` off) see the same row as **non-interactive text**, so the configured rest is never invisible. This is a change: P4 hid the chip entirely.

**H10. Exercise ⋮ menu.** P3 (new), P5
- **Change:** a bottom sheet, in Hevy's order:
  - Reorder exercises;
  - Replace exercise (= P5 "Switch exercise");
  - Add warm-up sets (inserts the free 40/60/80 ramp; Hevy charges for this);
  - Exercise notes (H12);
  - Remove exercise (red, confirm when it has logged sets).
- **P7 adds** Add to superset and Remove from superset. Show each group's colour as a pill and a 3 dp left rail on its cards; Hevy uses colour only [seen], so we add a group letter for colour-blind users.
- **Reorder** opens a sheet with a `ReorderableListView` of names and drag handles.
  - **Session order isn't persisted today:** v3 and v4 have no session exercise order column.
  - Store it like P4's session plan, in prefs `session.order.<sessionId>`, restored on resume and cleared on finish.
  - On finish, a changed order feeds the change set (H13).

**H11. Bottom of the exercise list, and minimising instead of closing.** P3
- **List bottom:**
  - accent **+ Add exercise**;
  - then a row with **[Workout settings]** (opens the §2.15-style sheet scoped to our settings: rest timer, effort scale, plate math, keep awake) and **[Discard workout]** (danger text, confirm);
  - also "Add exercise below" in each card's ⋮ menu, to answer review C11.
- **Header:**
  - replace the **X** (`GlassIconButton(Icons.close_rounded)`, :207) with a **chevron-down** that pops back to the shell while the workout continues. P2 #7 already badges History and Home shows `_ResumeBanner`;
  - the "Leave workout?" sheet (`_onBack`, :112–141) goes.
  - This removes the 3-tap exit path flagged in `uxLog.json` and keeps Discard away from the thumb's path while logging.

**H12. Duration sheet, and notes in-session.** P3 #6
- **Duration sheet:** tapping the elapsed time opens a glass "Duration" sheet (Hevy [seen S9]):
  - Active time and Started at (editable time picker);
  - one full-width **Pause workout** button, which becomes **Resume**;
  - P3's Pause button moves here, saving header space; the paused banner stays.
- **Notes:** the card shows the exercise's sticky note (`ExerciseNotesSummary`, existing) and makes it **editable in place** during the workout. Hevy can't do this (review C5).
  - **One-off workout notes** need `workout_sessions.notes`, which arrives in P7 (v5). Until then, only sticky notes.

**H13. Finish becomes a "save" summary, plus a celebration.** P3 #7, #8
- **Change:** P3's summary gains Hevy's Save-page fields that make sense offline:
  - an editable **title**;
  - **Duration** and **When** rows, editable with the existing `updateTiming`;
  - "Notes" once P7 adds the column.
- **Celebration first screen:**
  - headline "Workout **#12**" plus "3rd week in a row" (weekly streak, counted with P6's week start);
  - the P3 score numeral and band (Lab 2 requirement; hidden for Advanced per §4.3);
  - a **`PageView` with dots** of cards: one per PR (medal, value, exercise, kind), "This week" (days trained), and the overview (duration, sets, volume vs last time);
  - **Done** (`popUntil('/')`, as in P3).
  - Confetti is a skippable `CustomPainter` burst under 1 s, disabled with reduced motion.
- **Change set:**
  - when only **structure** changed (Hevy's trigger [doc S11]), show Hevy's binary choice, **[Update Push Day] [Keep original]**, with "3 changes · Details" expanding P3's `CheckboxListTile` list;
  - when only values changed, show nothing. Prefill from history already carries last time forward, so we don't silently rewrite routine targets as Hevy's default-on toggle does (§6.4).
- **Share:** share a PNG of a card. `share_plus` arrives in P6 for CSV export. No social.

**H14. Home becomes Hevy's Workout tab, without the feed.** P2 #10, [min]
- **Layout, top to bottom:**
  1. Greeting (existing) and the avatar that opens the drawer (P2 #6).
  2. **Next up** card (P2 `NextWorkout.resolve`). Hevy has nothing like it, so this is ours (§7.4). It shows the routine name, a 2-line exercise preview and a full-width accent **Start Push Day**.
  3. **Quick start:** a full-width tonal "**+ Start empty workout**" (Hevy's grey pill). This replaces the "Freeform" and "All routines" `GlassButton`s (`home_screen.dart:122–133`), matching P2's removal of "All routines".
  4. **Routines**, grouped by folder (H15), each card with a full-width **Start** button. This is Hevy's most-used path. Collapse folders past the first two to keep Home short.
- **Routines tab:** P2 #4's tab (Routines | Exercises) stays the management surface (reorder, duplicate, edit, folders). Its cards also get the full-width Start button, replacing the small play `GlassIconButton` (`routines_screen.dart:130`).

**H15. Folders = programs, with no migration.** P2 #4, P5
- v4 already has `routines.program_id` and `position`.
- Render routines as **collapsible sections**: one per program ("Starter Full Body · 2"), plus "My routines" for `program_id IS NULL`. Collapse state is kept in a Hive box.
- P5 `ProgramInstaller` is our "Save Program", which creates a folder, as Hevy's does [doc S16].
- **User-made folders**, plus drag between folders, need a `folder` column. Defer them to **P7 (v5)** and add the column to the P7 migration list.

**H16. The routine builder uses the logger's card.** P4 §3.8, P5
- **Change:** rebuild `_ExerciseTargetCard` as the session card without ✓ or PREVIOUS:
  - SET · KG · REPS rows, using the same set-type sheet (H2) for warm-up rows instead of P3's "Warm-up sets" stepper;
  - the rest row (H9) opens P4's per-set `RestPlanStrip` sheet.
- **Rep range** (`builderAdvanced`): tap the **REPS** header and choose Range (Hevy [doc S44]) instead of a separate max field.
- One visual language for planning and doing is the main reason Hevy feels learnable (P1).
- **Risk:** this is a larger rewrite of the builder. If time is short, keep P4's card and only adopt the rest row and rep-range header.

**H17. Exercise picker: two filters, Recent first, sticky Add.** P2 #5, [min]
- **Change:**
  - Under the `SearchBar`, two **FilterChip-style buttons**, "All equipment" and "All muscles". Each opens a sheet of options with icons; once chosen, the chip fills accent with a ✕.
  - This replaces the single horizontal muscle-chip row (`exercise_library_screen.dart:107–117`), which can't express equipment.
  - With an empty query: **Recent** (last 10 used) first, then P2's "Browse by muscle" grid, then A–Z.
- **Rows:** 48 dp thumbnail, name, "Chest · Dumbbell", a dark **Custom** chip for user exercises, and an ⓘ that opens exercise detail.
- **Pick mode:** a sticky bottom `FilledButton` "**Add 3 exercises**" (hidden at 0).
- **Keep ours:** synonyms and stems search, favourites, the beginner chip.
- **Tests:** equipment + muscle filters combine with AND; Recent respects `alreadyAdded`.

**H18. Exercise detail becomes a full screen with tabs.** P2 #13; pulls part of P8 forward
- **Change:** `exercise_details_sheet.dart` becomes `lib/screens/exercise_detail_screen.dart`, a `DefaultTabController(3)` with **Summary | History | How to** (another lecture `TabBar` use).
- **Summary:**
  - demo image;
  - primary and secondary muscles;
  - headline value + date;
  - `SegmentedButton` 3M / 1Y / All (**All is free**; Hevy limits free users to 3 months);
  - line chart;
  - metric `ChoiceChip`s: Heaviest · e1RM · Best set volume · Session volume · Reps;
  - **Records** list with medals;
  - an `ExpansionTile` "**Set records**": a rep-max table for r = 1–12 from P3's `pr_service`.
  - The table needs no migration, so **pull it forward from P8** "ExerciseRecordsScreen". The P8 item shrinks to timed and cardio records.
- **History:** each past session's sets; tap one to open the session detail.
- **How to:** P2's `ExpansionTile` steps and form cues (P5).
- **Mid-workout:** tapping the card's exercise name opens it (Hevy [doc S19]). The thumbnail keeps opening the machine photo.

**H19. History gets a calendar and streak.** P2 #9, P6
- **Add** a third `GlassSegmented` option, **Calendar**, to `history_screen.dart`:
  - two stat tiles at the top: "**N weeks** · streak" (consecutive weeks with ≥ 1 finished session, using P6's week start) and "**N days** · rest";
  - then a vertically scrolling month `GridView.count(crossAxisCount: 7)`, with workout days as filled accent circles and today outlined.
- **Taps:** a workout day opens the session (or a list sheet if there are several). A past empty day offers "**Log a past workout**", which starts a freeform session and sets the date on finish through P2 "Change date".
- **No future planning:** Hevy doesn't plan either; programs cover that.

**H20. Trends: take Hevy's free shapes.** P2 #8
- **Overview:** the weekly bar chart with Duration / Volume / Sets chips (Hevy's Profile chart) and a "this week" headline. Already close to `SimpleBarChart`.
- **Sets per muscle per week**, current vs previous period: Hevy charges for this, and for us it is free. The roadmap counts `countsAsHardSet` in P8 "Hard sets per muscle", but a plain set count by `muscleGroup` needs no migration, so **add a simple version in P2/P3 behind `strengthCharts`**.
- **Leave out** the leaderboard, strength level and monthly report (social or remote data).

**H21. Progress photos.** P2 #12
- **Adopt:**
  - a date caption on every thumbnail;
  - **Compare**: pick two and show them side by side;
  - one weight entry with a photo arrives with P8 measurements.
- **Skip for now:** Hevy's ghost overlay of the last photo needs a custom camera (the `camera` plugin), because `image_picker` uses the system camera. Defer to P8.

**H22. Workout settings additions.** P4 §3.12, P6
- **Keep screen awake during workouts:** Hevy has it [doc S10]. It needs `wakelock_plus`, a new dependency: pick a version that resolves on the upgraded SDK (Flutter 3.47.6 / Dart 3.13, per `IMPLEMENTATION.md` override 4) and record the reason in `decisions.md`. On by default; enabled only while `ActiveSessionScreen` is mounted.
- **Count warm-ups in stats:** Hevy offers it [doc S10]. We fix it to false through `SetType.countsForVolume`. Recommend **not** adding the toggle: it rewrites every chart and PR.
- **PR sound and rest sound:** P7 already owns sound choice. In P4, keep vibration plus the default sound.
- **Hearing-aid fix** (review C6): play the end-of-rest sound only through the notification channel (P4 `rest_timer_inapp`), never by holding an audio session open during rest.

### 7.4 Where our plan is already better (keep it; don't copy Hevy)

| Ours | Hevy | Source |
|---|---|---|
| **No feed; 4 task tabs** (Home / Routines / History / Trends) | Feed is the default tab and can't be removed (C3) | `main_shell.dart`, roadmap P2 |
| **Guest-first, offline-first, no account** | Account required; servers hold the data; sync losses (C2) | P1 |
| **Everything free:** unlimited routines and custom exercises, all-time charts, sets per muscle, warm-up ramp, progression, measurements | 4 routines, 7 custom exercises, 3 months of charts; warm-up calculator, set count per muscle and Trainer are Pro | roadmap §5 |
| **Left/right logging** for single-side exercises | None ("single vs double weight" was only "on our radar" in Jul 2026) [S49] | existing `nextSlot(unilateral:)` |
| **±step steppers:** 2 taps for +2.5 kg | Keypad typing for any change | P3 acceptance |
| **Per-set rest, warm-up rest, rest before the next exercise, and no timer after the final set** | Per exercise only | roadmap §3 |
| **Plate loadout inline** on barbell cards | Calculator button above the keyboard | `BarbellLoadout` |
| **Sticky exercise notes and machine photos** | Routine notes are fixed during a workout; exercise-level notes only "on radar" | `ExerciseNotesSummary`, camera badge |
| **Honest duration:** automatic gap exclusion, Pause | Manual fix after a forgotten Finish (C4) | P3 `SessionClock` |
| **Effort as RPE, RIR or Easy/Good/Hard**, in one fixed row (fits 320 dp) | RPE column only; an extra column squeezes 360 dp | P3 #3 |
| **Explicit change set**, derived changes off by default | "Update Routine Values" on by default | P3 #8 |
| **Next up rotation** on Home | No "next" concept (only a weekday widget) | P2 `NextWorkout` |
| **PREVIOUS scoped to the routine, with a global fallback, automatically** | A manual setting | P3 `previous_performance.dart` |
| **The rest alert says when it was late**; exact-alarm flow before the workout | No equivalent documented | P4 §3.12 |
| **Levels as presets** (Beginner hides controls, never data) | One UI for everyone; levels only in the paid Trainer | roadmap §4 |

### 7.5 Do not copy
- The social layer: feed, Discover, likes, leaderboards, Compare, "STRONGER" badges.
- Account-first onboarding, and the username requirement.
- Any free-tier cap, and the 150-set cap (a validation limit of about 300 is enough).
- The RPE as a **column** (width), and colour-only meaning (superset groups, set letters): always pair colour with a letter or label.
- Rest rows inside the set table (the Strong 6.0 lesson).
- Wheel pickers for open numeric input (Hevy's duration reversal). Wheels are OK only for short ranges.
- Silent routine rewrites on save.
- Light-grey PREVIOUS text below contrast; our contrast test must cover the set table.

### 7.6 Proposed session layout at 360×640 dp (fallback acceptance)

```
status bar                                   24
header (glass): ⌄  Push Day · 24:13   ⏱  [Finish]   56   (stats row 40 scrolls away)
──────────────────────────────────────────────
card header: (img) Bench Press        2/4  ⋮     48
note line (1 line, tap to edit)                 20
⏱ Rest 2:00 · 1 custom                          32
SET PREVIOUS        KG   REPS   ✓               24
row × n                                     48 each
+ Add set                                       40
──────────────────────────────────────────────
[rest panel while running, overlays]           (64)
set dock (glass): [− 60 kg +] [− 8 +] [✓ Log]   112  (incl. effort row 44 when on)
safe area                                        16
```

- **Visible set rows while idle:** 640 − 24 − 56 − 112 − 16 = 432 dp for the list. After the card chrome (124 dp) and "+ Add set" (40 dp), that leaves room for **5–6 set rows**. This beats P3's budget, in which one card filled 46% of the screen (`uxLog.json`).
- **While resting:** 64 dp fewer, so about 4 rows.
- **Columns at 328 dp** (360 − 2 × 16):

  | SET | PREVIOUS | KG | REPS | ✓ |
  |---|---|---|---|---|
  | 48 | flex (~120) | 64 | 48 | 48 |

  This fits at 320 dp with PREVIOUS shrinking to ~80 and wrapping.
- **Text scale 2.0:** rows grow, PREVIOUS wraps, and the dock goes two-line. Test this.

### 7.7 Verify on a device before building
- **Rest panel:** whether Hevy 3.1.x still has the large rest panel or only the one-row form (§2.12).
- **Minimise:** the minimised "workout in progress" bar and its actions (§1.4).
- **Unchecking:** whether a done row reverts to pending or prompts (§2.8).
- **Reorder:** the Reorder Exercises UI (§2.10).
- **Picker:** the multi-select UI and button label (§3.4).
- **Set row:** what the Aug 2026 set-row redesign changed (active row highlight, RPE colours).
- **Prefill and Add Set:** whether a rep-range placeholder logs the top or the bottom of the range when ✓ is tapped untouched, and whether "+ Add Set" copies the previous row.

---

## Sources

**Hevy help center** (read via the Zendesk API; all updated 1–5 Oct 2026):
- S1 Set types: https://help.hevyapp.com/hc/en-us/articles/34896293707927
- S2 Rest timer and default rest timer: https://help.hevyapp.com/hc/en-us/articles/35385404949143
- S3 Previous workout values: https://help.hevyapp.com/hc/en-us/articles/36011896355479
- S4 Previous values vs routine values: https://help.hevyapp.com/hc/en-us/articles/34105442929943
- S5 Routine and workout notes: https://help.hevyapp.com/hc/en-us/articles/34463684392983
- S6 Using exercise notes: https://help.hevyapp.com/hc/en-us/articles/36011779117591
- S7 Supersets and smart scrolling: https://help.hevyapp.com/hc/en-us/articles/35650286563095
- S8 Log a workout: https://help.hevyapp.com/hc/en-us/articles/35361530647959
- S9 Duration and pause: https://help.hevyapp.com/hc/en-us/articles/34513981310615
- S10 Workout settings: https://help.hevyapp.com/hc/en-us/articles/33882110558743
- S11 Update routine vs keep original: https://help.hevyapp.com/hc/en-us/articles/38387296276375
- S12 Live PR notifications: https://help.hevyapp.com/hc/en-us/articles/36012016405655
- S13 PRs and set records: https://help.hevyapp.com/hc/en-us/articles/35649367857175
- S14 Set records vs personal records: https://help.hevyapp.com/hc/en-us/articles/38279531346455
- S15 Build a program, folders: https://help.hevyapp.com/hc/en-us/articles/34953606698903
- S16 Routine and program library: https://help.hevyapp.com/hc/en-us/articles/36011518408983
- S17 Exercise library and custom exercises: https://help.hevyapp.com/hc/en-us/articles/35688251991575
- S18 Create, edit, duplicate custom exercises: https://help.hevyapp.com/hc/en-us/articles/34264544382615
- S19 Exercise performance tracking: https://help.hevyapp.com/hc/en-us/articles/35382889578135
- S20 Statistics: https://help.hevyapp.com/hc/en-us/articles/35702030346903
- S21 Calendar and streak: https://help.hevyapp.com/hc/en-us/articles/35380117933207
- S22 Body measurements and photos: https://help.hevyapp.com/hc/en-us/articles/35385479603479
- S23 Workouts vs routines: https://help.hevyapp.com/hc/en-us/articles/33703513582871
- S24 Social guide: https://help.hevyapp.com/hc/en-us/articles/35688036014231
- S25 Privacy, removing social features: https://help.hevyapp.com/hc/en-us/articles/34461853165079
- S26 Live Activity: https://help.hevyapp.com/hc/en-us/articles/35649846517399
- S27 Plate calculator: https://help.hevyapp.com/hc/en-us/articles/34518876511383
- S28 Warm-up calculator: https://help.hevyapp.com/hc/en-us/articles/35650921359639
- S29 RPE vs RIR: https://help.hevyapp.com/hc/en-us/articles/34490600233111
- S30 Units per exercise: https://help.hevyapp.com/hc/en-us/articles/34953292892823
- S31 Deleting sets and workouts: https://help.hevyapp.com/hc/en-us/articles/38030200802583
- S32 Estimated 1RM: https://help.hevyapp.com/hc/en-us/articles/36954464726167
- S33 Login options: https://help.hevyapp.com/hc/en-us/articles/34462203494679
- S34 Hevy Trainer settings: https://help.hevyapp.com/hc/en-us/articles/43572343844247
- S35 Widgets: https://help.hevyapp.com/hc/en-us/articles/36956630666647
- S36 Account and notification settings: https://help.hevyapp.com/hc/en-us/articles/33845807003671
- S37 Uninstall and reinstall (where data lives): https://help.hevyapp.com/hc/en-us/articles/38223672272791
- S38 Free vs Pro features guide: https://help.hevyapp.com/hc/en-us/articles/33106320824727
- S38 Set limit: https://help.hevyapp.com/hc/en-us/articles/34896183826455
- S38 Bodyweight exercise types: https://help.hevyapp.com/hc/en-us/articles/38386262243223

**hevyapp.com feature pages and screenshots:**
- S39 Track workouts: https://www.hevyapp.com/features/track-workouts/
- S40 Rest timer (running panel, compact bar, wheel): https://www.hevyapp.com/features/workout-rest-timer/
- S41 Workout log (Save Workout page, celebration): https://www.hevyapp.com/features/workout-log/
- S42 Live PR (toast, medal): https://www.hevyapp.com/features/live-pr/
- S43 Set types: https://www.hevyapp.com/features/workout-set-types/
- S44 Programming options (rep range, units): https://www.hevyapp.com/features/exercise-programming-options/
- S45 Routines and folders: https://www.hevyapp.com/features/gym-routines/
- S46 Workout settings: https://www.hevyapp.com/features/workout-settings/
- S47 Gym performance: https://www.hevyapp.com/features/gym-performance/
- S48 Start empty workout: https://www.hevyapp.com/features/start-empty-workout/
- S49 Community update, July 2026: https://www.hevyapp.com/community-updates/july-26/

**Stores and reviews:**
- S50 App Store listing, 10 iPhone screenshots and version history (3.0.13 → 3.1.16): https://apps.apple.com/us/app/hevy-workout-tracker-gym-log/id1458862350
- S51 Google Play listing and screenshots: https://play.google.com/store/apps/details?id=com.hevy
- S52 App Store review feed (US/GB/CA/AU, 2,000 reviews): https://itunes.apple.com/us/rss/customerreviews/page=1/id=1458862350/sortby=mostrecent/json (swap `us` for `gb`, `ca` or `au`)

**Third-party:**
- S53 Soma review (15 Sep 2026): https://trysoma.app/blog/hevy-app-review/
- S54 Sensai, Hevy vs Strong (4 Oct 2026): https://www.sensai.fit/blog/hevy-vs-strong-2026
- S55 Local research: `docs/plan/research/competitors.json` (Hevy and Strong entries), `sentiment.json`, `uxLog.json`
- S56 YouTube walkthroughs (metadata only; no transcripts available):
  - https://www.youtube.com/watch?v=prt51y5E2_c
  - https://www.youtube.com/watch?v=SskpQdROhbo
  - https://www.youtube.com/watch?v=asw1gri14f0
  - https://www.youtube.com/watch?v=tXRC-bDZagw
