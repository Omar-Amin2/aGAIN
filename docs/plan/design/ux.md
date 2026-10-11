# Workout Tracker: UI/UX overhaul and CSEN 1114 concept integration (design v1, 6 Oct 2026)

Design only. Nothing in `/Users/omaric/Developer/workout_tracker` or the course folder was changed. One dependency dry-run was done on the audit's scratch copy (`scratchpad/wt`).

---

## 0. What I checked in the code (and corrections to the audits)

| Fact | Where |
|---|---|
| SQLite schema is **version 3**. Migrations are a `Map<int, List<String>>`. The arch audit plans per-set rest (`set_rest_seconds`) as v4. | `db/database_helper.dart:24, 62-97` |
| Flutter 3.32.8, Dart ^3.8.1. These all exist in this SDK: `Checkbox.adaptive`, `Slider.adaptive`, `Radio(List)Tile.adaptive`, `Card.filled/outlined`, `SegmentedButton`, `NavigationBar`, `NavigationRail(leading/trailing)`, `CarouselView(onTap)`, `SearchBar`, `DropdownMenu(enableFilter)`, `ButtonStyle.backgroundBuilder`, `Icons.adaptive.arrow_back/more/share`. Radio still uses `groupValue` (RadioGroup came after 3.32). | Flutter SDK source |
| `hive ^2.2.3`, `hive_flutter ^1.1.0` and `flutter_launcher_icons ^0.14.4` (dev) resolve against the current lockfile. Dry run added 10 packages, no conflicts. | `flutter pub add --dry-run` on the scratch copy |
| `NavigationBar` wraps itself in its own `SafeArea`. Inside a floating capsule this must be `MediaQuery.removePadding(removeBottom: true)`, or the bottom inset is added twice. | `material/navigation_bar.dart:290` |
| The Scaffold FAB is placed against `contentBottom = bottom - bottomWidgetsHeight`, which is computed before `extendBody` changes the body. So a FAB on `MainShell`'s Scaffold sits above the floating bar with no manual `navClearance`. | `material/scaffold.dart:1093-1108` |
| Material's default text style is `bodyMedium`, and the theme sets it to `textSecondary`. That is why exercise names and set values render grey. 6 call sites rely on bodyMedium being secondary. | `app_theme.dart:110`; `common.dart:60,130`; `active_session_screen.dart:123,495`; `session_tile.dart:129`; `exercise_details_sheet.dart:194` |
| Correction: uxOther cites `lib/widgets/layout.dart:80`. The real file is `lib/theme/layout.dart:80-85`, the `Wrap` in `AdaptiveColumns`. | |
| Correction: uxLog suggests `textTertiary` 0.60. Recomputed, 0.60 is 4.48:1 on `glassFillStrong`, which fails. This doc uses 0.62. | §3 |
| `openRoutineBuilder()` is the only entry to the builder (7 call sites), so moving it to a named route is a one-function change. | `routine_builder_screen.dart:24` |
| iOS uses a hand-written UIScene host. Whether `AppLifecycleState.paused` fires has to be verified on a device. | README |
| Screenshot labels are wrong for two files: `pixel7_trends.png` shows History, and `promax_home.png` shows Settings. `android_small_workout.png` predates the "Rest" label change. | `docs/devices` |
| The app hard-codes `SystemUiOverlayStyle.light` (`app.dart:22`), uses `Brightness.dark` (`app_theme.dart:77`), and has white plate tags (`PlateColors.white`, `barbell.dart:274-294`, `trends_screen.dart:170`). All three break in a light theme. | |
| The notification small icon is `@mipmap/ic_launcher` (`rest_alert_service.dart:26`). A full-colour icon renders as a white square on Android. It needs its own drawable when the app icon changes. | |

## 1. Design principles (they decide every trade-off below)

1. **The logging loop must not gain taps.** About 20% of 1-2★ reviews blame redesigns that add taps or clutter (sentiment.json themes[1]). Today an unchanged set takes 1 tap, ±2.5 kg takes 2, and RPE takes 1. Each stays the same or gets cheaper.
2. **The visual identity lives in `AppPalette` and `ThemeData`; the widgets underneath are standard.** Every glass or plate surface is a real Material widget styled through component themes. A plain `ElevatedButton`, `Card` or `SegmentedButton` anywhere in the app is on-brand automatically, and the course widgets become visible without a visual regression.
3. **Each lecture concept goes where it fixes an audited problem.** If no such place exists, it gets a viva note and no code (§7).
4. **Storage split** (lectures.json tensions 1-2):
   - SQLite holds everything relational.
   - Hive holds only two small, non-relational, reactive documents: favorites and progress photos.
   - SharedPreferences holds scalar preferences.
   - No SQLite settings table.
5. **Accessibility is enforced by tests**: contrast tokens, tap-target guidelines, a 200% text scale, and semantics taps (§10).

Priority: **P0** blocks correctness or accessibility and should land before the next demo. **P1** is this overhaul. **P2** is later.

---

## 2. Keeping the glass and plate identity on standard widgets

| Custom today | Built on | Stays custom (the identity) |
|---|---|---|
| `GlassPanel` (`glass.dart:35-106`) | **`Card`**: transparent, `elevation: 0`, `RoundedRectangleBorder(side: glassBorder)`, `clipBehavior: antiAlias`, inside `BackdropFilter.grouped` | Blur and saturation filter, outer shadow, translucent fill |
| `PrimaryButton` (`buttons.dart:8-93`) | **`ElevatedButton(.icon)`** + `ElevatedButton.styleFrom`, set once in `elevatedButtonTheme` | The plate's "lower lip" (3 px darker bottom edge), drawn with `ButtonStyle.backgroundBuilder`. Needs `clipBehavior: Clip.antiAlias` so the lip follows the rounded corners. |
| `GlassButton` (`buttons.dart:96-147`) | **`OutlinedButton`**; glass fill via `backgroundBuilder` | Fill and blur |
| Header "Finish", summary secondary actions | **`FilledButton.tonal`** | n/a |
| `GlassIconButton` (`buttons.dart:150-183`) | **`IconButton`** with `IconButton.styleFrom(minimumSize: Size.square(48), shape: CircleBorder(side: glassBorder))` | Glass fill |
| `GlassSegmented` (`common.dart:176-229`) | **`SegmentedButton<T>`** (`showSelectedIcon: false`, `minimumSize: Size(0, 48)`) | Track and selected-pill colours from `segmentedButtonTheme` |
| `GlassChip` (`common.dart:142-173`) | **`FilterChip`** for filters, **`ChoiceChip`** for RPE and rest presets, **`ActionChip`** for the rest pill | Pill radius, accent selected border |
| `GlassNavBar` (`glass_nav_bar.dart:21-301`) | **`NavigationBar`** (transparent, `indicatorColor: transparent`) inside the existing glass capsule | The liquid lens: resting pill below the bar, magnifier above it with `IgnorePointer`, horizontal-drag `GestureDetector(excludeFromSemantics: true)` around the capsule. `onTapUp` is removed; `NavigationBar` handles taps and semantics. |
| `GlassNavRail` (`glass_nav_bar.dart:310-411`) | **`NavigationRail`** (transparent, `labelType: all`, `groupAlignment: -1`, `trailing:` avatar) | Glass capsule |
| `ScreenHeader(showBack: true)` on pushed screens | **`AppBar`** through the new `GlassScaffold.appBar` slot (transparent; `flexibleSpace` = blur when content scrolls under it) | Big Shoulders title font |
| `UserAvatar` (`common.dart:556-586`) | **`CircleAvatar`** (`backgroundColor: p.primary`, initials in `AppType.numeral`) inside a 48 dp `IconButton` | n/a |
| Tab-root `ScreenHeader` (Home, History) | stays | Large display title |
| `Backdrop` painters, `BarbellLoadout`, `PlateGlyph`, Big Shoulders numerals | stay | All of them |

```dart
// widgets/glass.dart: GlassPanel.build (sketch)
final shape = RoundedRectangleBorder(
  borderRadius: BorderRadius.circular(radius),
  side: BorderSide(color: borderColor ?? p.glassBorder));
final solid = !blur || MediaQuery.highContrastOf(context);   // new `blur` param, default true
Widget content = Padding(padding: padding, child: child);
if (onTap != null || onLongPress != null) {
  content = Semantics(container: true, button: onTap != null, label: semanticLabel,
      child: InkWell(onTap: onTap, onLongPress: onLongPress, customBorder: shape, child: content));
}
final fill = strong ? p.glassFillStrong : p.glassFill;
final card = Card(margin: EdgeInsets.zero, elevation: 0, shape: shape, clipBehavior: Clip.antiAlias,
    shadowColor: Colors.transparent, surfaceTintColor: Colors.transparent,
    color: solid ? Color.alphaBlend(fill, p.base) : fill, child: content);
final surface = solid ? card : ClipRRect(borderRadius: BorderRadius.circular(radius),
    child: BackdropFilter.grouped(filter: glassFilter(), child: card));
return (shadow && !solid) ? DecoratedBox(decoration: /* existing outer shadow */, child: surface) : surface;
```

`GlassScaffold` gains new slots, forwarded to its inner `Scaffold`:
- `appBar` (with `extendBodyBehindAppBar: true`, so the backdrop shows behind it),
- `floatingActionButton` and `floatingActionButtonLocation` (default `endFloat`),
- `drawer` and `endDrawer`,
- `endDrawerEnableOpenDragGesture` (default **false**, so the right-edge swipe doesn't fight Android's edge-back gesture).

Every component theme is added in `buildAppTheme`:
- surfaces: `cardTheme`, `drawerTheme`, `expansionTileTheme`, `listTileTheme` (title 16 w600, subtitle 13 secondary, `minVerticalPadding` → 56 dp rows; this fixes the mixed row styles in Settings),
- buttons: `elevatedButtonTheme`, `filledButtonTheme`, `outlinedButtonTheme`, `iconButtonTheme`, `floatingActionButtonTheme` (shape `RoundedRectangleBorder(AppRadii.md)`, same as PrimaryButton),
- inputs: `segmentedButtonTheme`, `chipTheme`, `checkboxTheme`, `sliderTheme`, `switchTheme` (one active colour, `success`), `searchBarTheme`, `dropdownMenuTheme`, `datePickerTheme`,
- navigation and status: `navigationBarTheme`, `navigationRailTheme`, `tabBarTheme`, `badgeTheme`.

Side benefit for the Egypt/Arabic plan: AppBar, Drawer, NavigationBar and TabBar mirror automatically in RTL. New code uses `EdgeInsetsDirectional`.

---

## 3. Tokens, contrast, light/dark

**Contrast on the Competition palette, recomputed.** The "card" background is 7% white over `#1E2124`, which works out to `#2E3133`. The calculation script is at `scratchpad/uxdesign/contrast.py`.

| Token | Now | New | Ratio now → new |
|---|---|---|---|
| `textSecondary` | white .62 | **.76** | 5.51 → 7.44 (card), 4.67 → 6.12 (strong) |
| `textTertiary` | .40 | **.62** | 3.21 → 5.51 (card), 2.88 → 4.67 (strong) |
| `glassBorder` (decorative card edge only) | .14 | **.16** | n/a (not required to meet 3:1) |
| **new** `controlBorder` (chip, stepper and field outlines) | (used .14) | white **.40** | 1.56 → 3.47 (card) / 3.11 (strong), meets 3:1 |
| `primary` (CTA fill) | `#E0393E` | **`#CC3338`** | white text 4.35 → 5.12. `PlateColors.red` stays `#E0393E` for plates, tags and charts. |
| **new** `dangerText` | (`#E0393E` = 3.02) | **`#FF7A7C`** | 5.22 (card) |
| **new** `navSelected` (selected icon) | red on pill, label 1.94 | icon `#FF7A7C`, label `textPrimary` w700 | icon 4.13, label 9.21 |
| `accent` `#F2C230` as text | 7.86 | unchanged | n/a |

**Light palette ("Chalk").** `AppPalette` gains:
- `brightness`, `controlBorder`, `dangerText`, `successText`, `accentText`, `navSelected`,
- `Color muscle(String group)`.

`AppPalettes.resolve(String id, Brightness b)` returns the dark or light variant of each of the 3 presets. The presets keep their hue; only surfaces and text change.

| Token | Value | Ratio |
|---|---|---|
| base | `#ECEAE4` | n/a |
| texture | black .06 | n/a |
| glassFill | white .72 (→ `#FAF9F7`) | n/a |
| glassFillStrong | white .92 | n/a |
| glassBorder | black .10 | n/a |
| controlBorder | black .48 | 3.68 |
| textPrimary | `#17191C` | 16.75 |
| textSecondary | `#17191C` at .72 | 6.81 |
| textTertiary | `#17191C` at .64 | 5.18 (card), 4.91 (base) |
| primary | `#C62D32` | white text 5.49 |
| accent (fills only) | `#F2C230` | dark text 9.66 |
| accentText | `#7A5C00` | 5.95 |
| dangerText | `#B3261E` | 6.21 |
| successText | `#1E7F45` | 4.78 (`#2EA35C` is 3.07, fails) |
| `muscle('Arms')` | steel `#6B7178` instead of the white plate | 4.69 |
| Garage-light primary | yellow with `onPrimary #1E2124` | 9.66 |

On light, chart bars that use yellow get a 1 px darker stroke, because yellow fill is 1.59:1 on the card.

**Theme mode**
- `SettingsController.themeMode` uses the SharedPreferences key `settings.themeMode` with values `system | light | dark`.
- Default is **`dark`**: it is the brand, all marketing screenshots are dark, it suits OLED, and existing installs keep their look.
- `MaterialApp(theme: buildAppTheme(resolve(id, light)), darkTheme: buildAppTheme(resolve(id, dark)), themeMode: …)`.
- `AnnotatedRegion<SystemUiOverlayStyle>` moves **inside** `MaterialApp.builder` and picks `.light` or `.dark` from `Theme.of(context).brightness`. Outside the builder, `ThemeMode.system` cannot be resolved.

**High contrast (P2).**
- `MediaQuery.highContrastOf(context)` (iOS Increase Contrast), or a Settings switch `settings.highContrast` ("Gym mode"), turns on:
  - solid surfaces (`GlassPanel` `solid` path),
  - `controlBorder` on every card edge at 1.5 px,
  - the stepper numeral at 36 instead of 30.

**Text-colour bug (P0)**
- Set `bodyMedium` to `textPrimary` in `app_theme.dart:110`.
- At the 6 call sites listed in §0, use `context.secondaryText` (a new helper: `bodyMedium.copyWith(color: p.textSecondary)`).
- This turns "Lat Pulldown" (`active_session_screen.dart:593`), the logged values (`:825`), the rest chip (`:965`) and the SessionTile title (`session_tile.dart:72`) white again.

---

## 4. Global IA and navigation

**1. Shell (`screens/main_shell.dart`)**
- Tabs stay 4: Home, Routines, History, Trends.
- Width rules (`useNavRail` becomes `windowSize != compact`):

  | Width | Navigation |
  |---|---|
  | < 600 | `AppNavBar` (NavigationBar in the glass capsule) |
  | ≥ 600 | `AppNavRail` (NavigationRail) |

  This fixes the 800 dp Android tablet in portrait, which today gets the phone bar (`theme/layout.dart:29`).
- Icons are platform-specific through `AppIcons`:

  | Tab | iOS (`CupertinoIcons`) | Android (Material) |
  |---|---|---|
  | Home | `house` / `house_fill` | `home_*` |
  | Routines | `list_bullet` | `list_alt_*` |
  | History | `calendar` | `calendar_month_*` |
  | Trends | `chart_bar_alt_fill` | `insights_*` |

- No `Badge` on History (UX round 2; it was a dot while `history.inProgress.isNotEmpty`). The
  workout-in-progress bar above the tab bar shows an unfinished workout on every tab, so a dot on
  History would point at nothing there (lecture concept skipped, decisions.md).

**2. Secondary destinations: `endDrawer: MainDrawer()`** on the shell Scaffold.
- Opened from the Home avatar and from the rail's trailing avatar.
- Header: `CircleAvatar`, name, and the app mark through `Image.asset`.
- `ListTile`s:
  - Progress photos,
  - Exercise library (jumps to Routines › Exercises),
  - Settings,
  - RPE guide,
  - About & licences (`AboutListTile`, crediting free-exercise-db under The Unlicense),
  - Log out (only when an account exists).
- Settings costs one extra tap (it's rare). In return Photos, Library and Help become discoverable, and tablets finally get a way into Settings (uxOther `main_shell.dart:29-34`).

**3. Routines tab gets `DefaultTabController(length: 2)` with `TabBar`: Routines | Exercises.**
- This fixes the library hidden behind an unlabelled book icon (`routines_screen.dart:35-40`).
- The current sub-tab is mirrored in `ValueNotifier<int> _routinesSubTab`, owned by `MainShell`. The Drawer can then open Exercises, and the shell FAB can change its label.

**4. Trends gets `TabBar`: Overview | Lifts | Goals** on compact and medium widths. Expanded widths keep the 2-column dashboard. This fixes Goals sitting at the bottom of a ~2,000 px scroll.

**5. Goals also appear on Home.** The "This week" tile shows "1 of 4 workouts" with a ring. Tapping it opens Trends › Goals.

**6. Named routes (`lib/app_routes.dart`; `app.dart` drops `home:`).**

| Route | Screen | Arguments (Map) | Returns |
|---|---|---|---|
| `/` (`initialRoute`) | `AuthGate` | none | n/a |
| `/settings` | `SettingsScreen` | none | n/a |
| `/library` | `ExerciseLibraryScreen` | `{'pickMode': bool, 'alreadyAdded': Set<String>}` | `List<Exercise>` |
| `/routine-builder` | `RoutineBuilderScreen` | `{'routine': Routine?}` | n/a |
| `/workout-summary` | `WorkoutSummaryScreen` | `{'sessionId': String}` | n/a |
| `/progress-photos` | `ProgressPhotosScreen` | none | n/a |
| `/setup` | onboarding setup (if the onboarding doc adopts it) | none | n/a |

- `onUnknownRoute` goes to `/`.
- The builder needs its arguments in `initState`, so it reads them inside the route-table builder:
  ```dart
  (ctx) { final a = ModalRoute.of(ctx)!.settings.arguments as Map<String, Object?>?; return RoutineBuilderScreen(routine: a?['routine'] as Routine?); }
  ```
- `WorkoutSummaryScreen` reads `ModalRoute.of(context)!.settings.arguments as Map` in `build`, which is the slide's pattern verbatim.
- `ActiveSessionScreen` keeps constructor injection of its controller (tension 5). It uses `adaptiveFullscreenRoute()`: `CupertinoPageRoute(fullscreenDialog: true)` on iOS, otherwise `MaterialPageRoute(fullscreenDialog: true)`.

**7. "Up next" logic**
- Pure function `RoutineRotation.nextUp(...)` in `lib/services/routine_rotation.dart`, replacing `_featuredRoutine` (`home_screen.dart:194-201`):
  1. Candidates are routines with ≥1 item, ordered by `routines.position` (new column, §8).
  2. No finished sessions: return the first candidate.
  3. Otherwise take the routine of the newest finished session, `last`, and pick the next candidate after `last` in position order, wrapping around.
  4. If that routine was finished less than 20 h ago, step forward again.
  5. If every candidate was done in the last 20 h, return the least recently done.
  6. If the newest session was freeform or its routine was deleted, return never-done routines first (by position), then the least recently done.
  7. If no routine has items, return the first routine with an "Add exercises to start" CTA.
- Example: Push/Pull/Legs, done Pull yesterday → Legs.

---

## 5. Screen by screen

### 5.1 Welcome → Auth → setup (onboarding length)

The questions and the starter routines belong to the levels/onboarding doc. This section is the UI shell.

- **P1 Onboarding length.**
  - Today: Welcome → 4-field sign-up for a device-only account → empty Home → builder → an 866-item picker → builder (weights at 0) → Home. About 7 screens, 10+ taps, plus typing.
  - Target: **≤ 3 screens and ≤ 8 taps from cold start to the first logged set, with no typing.**
  - Path: Welcome ("Start training"), then one `SetupScreen`, then a starter routine (one tap saves it and makes it Up next), then Home › Start, then Log.
- **P1 SetupScreen.** Three `SegmentedButton`s:
  - Units kg | lb, defaulted from the locale (lb for `en_US`, `en_LR`, `my_MM`),
  - Experience New | Some | Experienced,
  - Days 2 | 3 | 4 | 5 | 6. This becomes the first weekly goal.
- **P1 Account (if the account-optional decision lands).**
  - "Start training" is the `ElevatedButton`.
  - "I have an account on this phone" is a `TextButton`.
  - Remove "Confirm password", since the show/hide toggle covers it (`auth_screen.dart:97-161`).
- **P1 Tablets.** Welcome, Auth, Setup, the New-exercise sheet and the Goal sheet are constrained to `maxWidth: 480`, centred. Today they stretch to about 1,056 dp.
- **P2 Welcome hero.** `BarbellHero(height: (MediaQuery.sizeOf(context).height * 0.14).clamp(72, 140))`.
- **P0 Notification permission.** Ask before the workout, never mid-set (`rest_alert_service.dart:42-55`). On the first Start, show an in-app card: "Get a buzz when rest is over?" with Allow / Not now. The rest-timer doc owns the exact-alarm policy.

### 5.2 Shell and navigation bar

- **P0 TalkBack bug.** Activating a tab through the screen reader selects Home (`glass_nav_bar.dart:130-135`). Moving to `NavigationBar` fixes it structurally. Test: `tester.semantics.tap(find.bySemanticsLabel('Trends'))` selects index 3.
- **P1 Selected contrast.** Label 1.94:1 → `textPrimary`; icon `navSelected`.
- **P1 Reduced motion.** When `MediaQuery.disableAnimationsOf`:
  - the lens jumps instead of springing (`glass_nav_bar.dart:73`),
  - the rail drops `easeOutBack` (`:365`).
- **P1 Large text.** At text scale > 1.5, `labelBehavior: onlyShowSelected`.

### 5.3 Home (before → after)

**Before** (`android_small_home.png`, 360 dp):
- "Pull Day, last done yesterday" is promoted, which is the wrong workout.
- Freeform and All routines are equal-weight buttons. "All routines" duplicates the tab directly below it.
- Recent activity starts under the nav bar.
- The selected "Home" label is red on the pill.
- On iPad (`ipad_home.png`) about 60% of the screen is empty.

**After:**
1. Header "Hi, Alex" with a `CircleAvatar` 48 dp hit area that opens the Drawer.
2. Resume banner, if any. Discard becomes an `OutlinedButton` in `dangerText`.
3. **"Up next" card** (P1):
   - Routine from `nextUp`, e.g. "Leg Day · last done Sat · 3 exercises", muscle tags, `ElevatedButton` "Start workout".
   - If the routine is empty: `OutlinedButton` "Add exercises to start", which pushes `/routine-builder`. Today a 50%-opacity disabled button appears with no explanation (`home_screen.dart:247`).
4. **`CarouselView`** "Your routines" (`itemExtent: 220`, `shrinkExtent: 160`) (P1):
   - Tapping changes the featured routine; it does not start it, so there are no accidental starts.
   - The selected item gets an accent border.
   - Fixes "no way to start another routine from Home" (uxOther `home_screen.dart:119`).
5. One full-width `OutlinedButton.icon` "Freeform workout" (P1). "All routines" is removed.
6. This week (P1):
   - `StatTile` "1 of 4 workouts" with a goal ring when a weekly goal exists, otherwise a count.
   - `StatTile` "4.7k kg".
7. Recent activity: 3 items on phones, 5 on tablets. "See all" becomes a `TextButton` with a 48 dp minimum (P0 tap target; `home_screen.dart:169-173`).
8. **Expanded width** (P1). Left: Up next, carousel, This week, mini weekly bars. Right: Recent activity and Goals. Add a "Next up" `SectionLabel` so both columns start on the same baseline.

### 5.4 Routines › Routines and Routines › Exercises

**Before:** a book-icon button, an add button, and cards with no "last done". Routines are sorted newest-created first (`routine_repository.dart:14`), so a Push/Pull/Legs split reads Legs/Pull/Push.

**After:**
- **P1 TabBar** Routines | Exercises.
- **P1 FAB** `FloatingActionButton.extended`:
  - "New routine" on the Routines sub-tab, "New exercise" on the Exercises sub-tab.
  - Shape `RoundedRectangleBorder(AppRadii.md)`, matching the PrimaryButton plate.
  - `endFloat`, on the `MainShell` Scaffold, shown when `_index == routines`, driven by `ValueListenableBuilder(_routinesSubTab)`.
  - **`AppPlatform.isIOS ? null : FAB`.** On iOS the same action is an `IconButton(Icons.add)` in the header actions (the slide 14 example).
  - Hidden while `MediaQuery.viewInsetsOf(context).bottom > 0`, so it can't cover search results above the keyboard.
- **P1 Routine list** = `ReorderableListView.builder`:
  - Card: name, "Last done Tue" (or "Not done yet"), muscle tags, exercise names.
  - Play `IconButton.filledTonal` (48 dp).
  - `PopupMenuButton(icon: Icon(Icons.adaptive.more))` with Start / Edit / **Duplicate** / Delete.
  - Drag handle 48 × 48. Reordering writes `routines.position`.
- **P1 Exercises sub-tab** = `ExerciseLibraryView`, the body extracted from `ExerciseLibraryScreen`:
  - `SearchBar` with hint "Search 866 exercises". Synonym and normalisation search is defined in the library doc. Results show a count, e.g. "82 exercises".
  - Filter row of `FilterChip`s: ★ Favorites, Chest … Core. An equipment `FilterChip` row is P2.
  - Sort: `IconButton(Icons.sort)` opens a sheet of `RadioListTile.adaptive<LibrarySort>` (Relevance | A–Z | Recently used).
  - **"Browse" grid**, shown when the query is empty and no filter is set: `GridView.count(crossAxisCount: compact 2 / medium 4 / expanded 8, shrinkWrap: true, physics: NeverScrollableScrollPhysics())`.
    - 8 `GlassPanel` cards: Favorites, Chest, Back, Legs, Shoulders, Arms, Core, My exercises.
    - Each has `Image.asset('assets/images/muscles/<g>.webp', excludeFromSemantics: true)`, a name and a count. Tapping sets the filter.
    - Children are built with `[...MuscleGroups.all.map((g) => MuscleGroupCard(g)).toList()]`.
  - Rows:
    - the thumbnail is the cached first demo frame when `DemoService.isCached`, otherwise the muscle icon;
    - the camera badge only shows when a photo exists (uxOther `exercise_library_screen.dart:256`);
    - trailing star `IconButton` (48 dp) toggles the Hive favorite. The row sits inside `ValueListenableBuilder(valueListenable: favorites.listenable())`.

### 5.5 Library pick mode (`/library` with `{'pickMode': true}`)

- **P1 Checkboxes.** Trailing `Checkbox.adaptive` replaces the hand-drawn circle (`exercise_library_screen.dart:232-244`), so the checked state is announced. The row tap toggles it.
- **P1 Preview.** A leading-edge info `IconButton` (48 dp) opens `showExerciseDetails`, so beginners can see a demo before adding (uxOther `:155`).
- **P1 Ordering.** Sections: Favorites, Recently used, All. The bottom `ElevatedButton` reads "Add 3 exercises".

### 5.6 Exercise details sheet (`widgets/exercise_details_sheet.dart`)

- **P1 Header.** Name plus a ★ `IconButton` (Hive), then chips for muscle, equipment and level.
- **P1 Demo** (`widgets/exercise_demo.dart`):
  - First view uses **`Image.network(DemoService.baseUrl + path, loadingBuilder: progress, errorBuilder: offline message)`** while `DemoService.prefetch([e])` writes the file. Later views use `Image.file` (tension 7: offline-first unchanged).
  - Tap to pause, with a play/pause overlay (WCAG 2.2.2).
  - `semanticLabel: '${name}, start position'` / `'end position'`.
- **P1 Instructions.** `ExpansionTile` "How to do it · N steps":
  - shows 3 steps,
  - `initiallyExpanded` when the user has logged fewer than 3 sessions with this exercise.
  - The dataset goes up to 24 steps (uxOther `:43`).
- **P1 Notes.** Autosave with a 600 ms debounce and a save in `dispose()`. Today, swiping the sheet away silently loses text (`:185`).
- **P2 Photo.** `ExpansionTile` "Setup photo", expanded when a photo exists or the equipment is Machine or Cable.

### 5.7 Active session (before → after)

**Before** (`android_small_workout.png`):
- A red Finish competes with Log.
- The rest panel sits at about 23% from the top and shows 1:30 while the card chip shows 2:00.
- "Lat Pulldown" renders grey.
- Steppers are 40 dp and RPE chips 32 dp.
- "Log set 1" is at 71% and drifts about 28 dp lower with every logged set.
- One card fills 46% of the screen.

**After** (portrait phone):
- **Header.** Close `IconButton` (48 dp), title, elapsed time and totals. The literal `'   '` spacing (`:224`) becomes a `SizedBox`. **Finish = `FilledButton.tonal`** (P1), not red.
- **Cards** = `GlassPanel(blur: false)`, solid. That removes about N blurred panels per tap (P1; uxLog perf finding).
- Card header row:
  - thumbnail (48 dp hit area),
  - name in `textPrimary` w700,
  - "Target 4 × 10 · 55 kg",
  - done badge,
  - rest `ActionChip` "2:00" (48 dp hit area) moved into the header row from its own row (`:628-634`).
- **Set table** (P1), `Table(columnWidths: {0: IntrinsicColumnWidth(), 1: FlexColumnWidth(), 2: FlexColumnWidth(), 3: FixedColumnWidth(48)})`:

  | Set | Previous | kg × reps | Done |
  |---|---|---|---|
  | 1 | 57.5 × 10 | 57.5 × 10 | `Checkbox.adaptive` |

  - Rows are **pre-allocated to the target set count**, so logging fills a row in place and the controls below **never move**.
  - Pending rows are tertiary. The current row has an accent left bar. Logged rows are primary and show a trophy chip on a PR.
  - Freeform rows = logged + 1.
  - Single-side sets show L and R sub-rows, each with its own checkbox.
  - Ticking a pending row logs that row's prefilled values. That gives the requested one-tap "check off sets" (wishlist[9]). Unticking deletes the entry but keeps its values in the row, so ticking again restores it.
  - "Previous" and the prefill come from the logging/prefill doc: `Map<exerciseId, List<SetEntry>>` from the last finished session.
- **Steppers** stay (the fast path):
  - 56 dp tall, ± buttons 48 × 56, value area `HitTestBehavior.opaque`.
  - Semantics: `Semantics(label: 'Weight, 55 kilograms', hint: 'Double tap to type', onIncrease:, onDecrease:)`.
  - **P0 number entry.** The weight dialog selects all text on open (`TextSelection(baseOffset: 0, extentOffset: len)`), uses `textInputAction: done` and submits on Done. A matching reps dialog (digits, 1-999) is added. Today typing appends (55 → 5560; `:529`).
  - P1: these dialogs become a bottom-sheet keypad.
- **`ElevatedButton` "Log set 3"**, 56 dp. Its position is constant.
- **RPE (P0 data fix).** Chips leave the card. After a set is logged, the **rest dock** shows "How hard was set 2?" with `ChoiceChip` 6-10 (44 dp, padded to a 48 dp hit area). The value is written to the *last logged* set via `SessionRepository.updateSet`. This fixes the bug where the RPE was attached to the next set (`:751`, `active_session_controller.dart:212,226`). Beginner level hides the row (levels doc).
- **Rest dock** (P1):
  - A `Positioned` overlay at the bottom, above the home indicator. The list reserves the running height (136 dp) as bottom padding, with **no `AnimatedSize` in the flow** (`:290`).
  - Idle: one line, "Next: Lat Pulldown · set 3 · rest 2:00". This is the single rest value; the Settings default no longer shows (`:327`).
  - Running: ring (40), countdown numeral (32), −15 / +15 / Skip as 48 dp `OutlinedButton`s, then the RPE row.
  - At zero: green "Go: set 3 +0:12" count-up, a 3-pulse haptic, and `SemanticsService.announce('Rest over. Set 3, Lat Pulldown')`.
  - Tapping the dock opens a sheet with a big ring sized `(MediaQuery.sizeOf(context).height * 0.25).clamp(120, 220)` (readable from the bench), presets as `ChoiceChip`s, and the stepper.
- **Lifecycle.** `_ActiveSessionScreenState with WidgetsBindingObserver` (P1):
  - `paused`/`hidden`: `_rest.onBackground()` schedules the alert for the *remaining* time.
  - `resumed`: `_rest.onForeground()` cancels it, refreshes, and suppresses the haptic if rest ended while away.
  - This removes the duplicate alert while the app is open (tension 8). Verify with the UIScene host (§12).
- **Landscape tablets.** `OrientationBuilder`: landscape and not compact gives `Row(exercise list | 360 dp side panel: expanded rest + current set)`; portrait uses the bottom dock (P2).
- **Leave sheet** (`android_small_back.png`) (P1):
  - "Finish & save" `ElevatedButton`, "Discard" `OutlinedButton` in `dangerText` with a `controlBorder` outline (today both are red), "Keep going" `AdaptiveTextButton`.
  - Finishing from the sheet passes `skipConfirm`, so 3 taps become 2 (`:147`).
- **P0 Finish dead-end.** Wrap `_close` in try/catch/finally: reset `_closing`, show "Couldn't save. Your sets are safe, try again.", and pass `loading: _closing` to the button (`:98`).
- **P1 Swipe-delete.** A SnackBar with Undo, plus `CustomSemanticsAction('Delete set')` (`:782`).
- **P0 Double-tap guard.** Compute the next slot inside the controller (`:717`).

### 5.8 Workout summary (new; the Lab 2 result-screen pattern)

**Route.** `_close(save: true)` calls `nav.pushReplacementNamed('/workout-summary', arguments: {'sessionId': id})`. Back returns to Home. This replaces the "Workout saved 💪" SnackBar (`:108`).

**Score** (`lib/services/workout_score.dart`, pure):
- For each exercise with a target:
  - `w = targetWeight > 0 ? targetWeight : 1` (rep-based for bodyweight),
  - `planned = targetSets × targetReps × w`, ×2 for single-side,
  - `actual = Σ reps × (weight > 0 ? weight : 1)`,
  - `ratio = min(actual / planned, 1.5)`.
- `score = round(100 × Σ(targetSets·ratio) / Σ targetSets)`.
- Exercises added mid-workout count toward volume, not the score.
- Freeform workouts have no score; the hero shows volume and sets.

**Bands** live in `lib/data/summary_bands.dart` as `const List<Map<String, Object>>`, rendered with `...bands.map(...)`:

| Range | Label |
|---|---|
| 0-49 | "Light day" (non-judgmental copy: "Every session counts") |
| 50-74 | "Solid session" |
| 75-99 | "On target" |
| ≥100 | "Beat the plan" |

Any PR in the session adds a "PR day" badge rather than replacing the band.

**Layout**
- Hero % in `AppType.numeral((MediaQuery.sizeOf(context).height * 0.12).clamp(56, 120))`.
- Row: duration, sets, volume vs last time (±%).
- PR list: at most one per exercise per session, consistent with the PR-math fix.
- Per-exercise "today vs last time".

**Actions**
- `FilledButton.tonal` "Update Pull Day targets", only if the drafts differ from the targets.
- "Save as routine" for freeform workouts.
- `ElevatedButton` "Done": `popUntil(ModalRoute.withName('/'))`, which is the Lab 2 reset.

### 5.9 History and session detail

- **P1 Tile icons.** The identical yellow dumbbells (`pixel7_trends.png`, which actually shows History; `session_tile.dart:52-63`) become a date block: day number plus weekday, ringed in the routine's main muscle colour. Sessions with a PR get a "PR" badge.
- **P1 Session detail actions.** `OutlinedButton.icon` **"Change date"**:
  ```dart
  showDatePicker(context: context, initialDate: session.date, firstDate: DateTime(2000),
                 lastDate: DateTime.now(), helpText: 'Workout date')
    .then((picked) { if (picked == null) return; /* keep time-of-day */
       history.moveSession(session.id, DateTime(picked.year, picked.month, picked.day,
           session.date.hour, session.date.minute)); });
  ```
  - `firstDate` is 2000 so imported old logs stay valid.
  - If the picked date is today and the time-of-day is in the future, clamp to `now - duration`.
  - `.then()` with a null check on cancel is the slide's pattern.
- **P1 More actions.** "Save as routine" and "Repeat workout" above Delete. Delete becomes an `OutlinedButton` in `dangerText`.
- **P2 Heatmap.** A month heatmap at the top: `GridView.count(crossAxisCount: 7, shrinkWrap: true)`, cells coloured by volume. Tapping a day filters to it.
- **P1 Period control.** `GlassSegmented` becomes `SegmentedButton<HistoryPeriod>`.

### 5.10 Trends (before → after)

**Before** (`ipad_trends.png`, `se_trends.png`):
- The 1RM card ends about 300 px above the PR card (Wrap gap).
- `d/M` labels.
- The partial current week is drawn yellow next to full weeks, so it looks like a drop.
- 36 "PRs" over 24 sessions.
- "Epley formula" jargon.
- Goals at the bottom, delete by long-press only (`:379`).
- An 866-item goal dropdown (`:511-519`).

**After**
- **Phone (P1): TabBar.**
  - **Overview:**
    - `SegmentedButton` 4W | 12W | All, which makes the "All-time progress" subtitle true;
    - tiles;
    - weekly bars with `DateFormat.MMMd()` labels and the current week outlined with "so far";
    - "Working sets per muscle / week" with kg volume as a toggle.
  - **Lifts:**
    - exercise picker = `DropdownMenu<String>(enableFilter: true, requestFocusOnTap: true)` over exercises that have logged sets;
    - chart with start/end dates and min/max ticks, y-range ≥ 10% of the latest value;
    - caption "+12.5 kg since Aug 10", metric renamed "Estimated max (1 rep)" with an (i) explanation;
    - PR rows are tappable and open an exercise-history sheet. Row text: "Heaviest 117.5 kg · e1RM 137 kg (Sep 26)".
  - **Goals:**
    - each card has trailing `PopupMenuButton(Icons.adaptive.more)` with Edit / Delete. The long-press hint is removed.
    - "+ Add goal" becomes `TextButton.icon` (48 dp; `:332-341`).
    - The weekly target is `Slider.adaptive(min: 1, max: 7, divisions: 6)` with a value `Text` (CupertinoSlider shows no label). This structurally removes the 0.4 → 0 CHECK crash (`trends_screen.dart:475`).
- **Expanded (P1).** No tabs. Rows are paired with `IntrinsicHeight` + `CrossAxisAlignment.stretch`: (weekly, muscle) and (1RM, Goals). PRs go full width.
- **Landscape (P2).** `OrientationBuilder` on Lifts: chart and PR list side by side.
- **P1 Chart semantics.** One `Semantics(label: 'Weekly weight lifted, last 8 weeks: Aug 10 16.6k kg … this week so far 4.7k')` with `ExcludeSemantics` on the parts.

### 5.11 Settings (before → after)

**Before** (`promax_home.png`, which actually shows Settings):
- A disabled "Dark mode" switch showing ON, with "Light glass themes arrive in Phase 3".
- Three row styles in one card.
- A "Language" placeholder.
- A Body profile whose data nothing reads.
- "Cloud sync & AI coach — Phase 4".
- Appearance above Units.
- "Default rest: Used unless a routine sets its own", which is wrong.

**After**
- **Scaffold (P1).** `SettingsBody` is shared; only the scaffold differs:
  - **Android:** `GlassScaffold(appBar: AppBar(title: Text('Settings')))`.
  - **iOS:** `CupertinoPageScaffold(navigationBar: CupertinoNavigationBar(middle: Text('Settings'), backgroundColor: p.base.withValues(alpha: .7)), child: Scaffold(backgroundColor: Colors.transparent, body: Backdrop(child: SettingsBody())))`.
    - A translucent `CupertinoNavigationBar` blurs by itself, which matches the glass look.
    - The nested `Scaffold` is required: `CupertinoPageScaffold` provides no `Material`, which ListTile and TextField need, and no SnackBar host.
  - The choice is made with `AppPlatform.isIOS` and typed as `PreferredSizeWidget`, as on the slide.
- **Training:**
  - Units `SegmentedButton<WeightUnit>` (kg | lb).
  - Default rest `Slider.adaptive(min: 15, max: 600, divisions: 39)` plus a value `Text`; copy "For new routines and freeform workouts". Going from 1:30 to 3:00 drops from 6 taps to 1 drag.
  - Rest alerts `SwitchListTile.adaptive`. A `_NotificationStatus` StatefulWidget loads the permission in `initState` (async, then `setState`) and re-checks in `didChangeAppLifecycleState(resumed)` after "Open Settings". If permission is denied it shows "Notifications are off · Open Settings".
  - P2: bar weight `SegmentedButton` 20 | 15 | 10 kg, which fixes the loadout assuming a 20 kg bar (`barbell.dart:65`).
- **Appearance:**
  - **Theme `SegmentedButton<ThemeMode>`** (System | Light | Dark, with icons) replaces the dead switch.
  - Preset swatches.
  - Background list.
- **Data:** a host section for Export and Delete-all from the data doc.
- **Account:** `CircleAvatar`, name, Edit; Log out as `OutlinedButton` in `dangerText`.
- **About:** version, licences.
- **Removed until real:** the Language row, Coming soon, any "Phase N" text, and the Body profile UI (the table stays; body weight moves to progress photos and later to the body-weight history doc).

### 5.12 Routine builder (`screens/routine_builder_screen.dart`)

- **P1 Header.** `AppBar` with the delete `IconButton` in `actions`.
- **P1 Empty state.** While there are no drafts, "Add exercises" is the `ElevatedButton` and Save is disabled (`:327-335`, `:370-379`).
- **P1 Rest row.** The rest panel moves below the list, collapsed to one row: "Rest 1:30 for every exercise · Change" (`:272-317`).
- **P1 Defaults.** Default the name to "Routine N". Prefill from the last set; weight blank with hint "0" (`:132-138`).
- **P1 Validation.** On failure show "Fix 2 fields" and `Scrollable.ensureVisible` the first one. Validate the `_Draft` controllers directly, not only the visible cards (`:151-181`).
- **P1 Touch targets and undo.** Drag handle 48 × 48 (`:416`). Remove gets a SnackBar with Undo (`:452`). Fix the thumbnail label to "Details for X" (`:423-429`).
- **P2 Tablet two-pane.** On expanded widths: builder (max 560) on the left, an embedded `ExerciseLibraryView(pickMode: true, onPick:)` on the right.

### 5.13 Progress photos (new, P1). Hive + image_picker, the slides 92-97 demo

- **Route** `/progress-photos`, opened from the Drawer.
- **Grid.** `ValueListenableBuilder(valueListenable: progressPhotos.listenable(), …)` around `GridView.builder` (3 columns compact, 5 expanded), newest first, `Image.file(..., cacheWidth: 360)`.
- **Add.**
  - Android: FAB.extended "Add photo". iOS: the `AppBar` action.
  - The chooser is a `SimpleDialog` with `SimpleDialogOption`s on Android and a `CupertinoActionSheet` on iOS:
    - **Take photo**: `pickImage(source: camera, preferredCameraDevice: CameraDevice.front, imageQuality: 85, maxWidth: 1440)`, dated now.
    - **Choose photos**: `pickMultiImage(limit: 10)`, then one `showDatePicker` for the batch (default today).
  - An optional weight field, unit-aware.
- **Compare (P2).** Pick 2 photos. `OrientationBuilder`: portrait shows an overlay whose opacity is a `Slider.adaptive`; landscape shows them side by side.
- **Delete.** Confirm, delete the file (ignore if missing), then `box.delete`.
- **Privacy.**
  - Files go to `documents/progress/`, never the gallery, stored as relative paths (container paths change on reinstall).
  - Update `NSCameraUsageDescription` / `NSPhotoLibraryUsageDescription` copy, which today mentions only machine photos (`Info.plist:61-64`).

---

## 6. Cross-cutting

**Tap targets (all to ≥ 48 dp; P0)**

| Control | Now | Fix |
|---|---|---|
| Stepper ± (`active_session_screen.dart:868`) | 40 | 48 × 56 |
| RPE chip (`:922`) | 32 | `ChoiceChip`, 44 tall + padded hit area |
| Timer buttons (`:363`) | 36 | 48 `OutlinedButton` |
| Rest chip (`:955`) | about 30 | `ActionChip`, padded |
| RPE info (`:687`) | text-sized | `IconButton` |
| Thumbnail (`:586`) | 44 | 48 InkWell |
| `GlassIconButton` (`buttons.dart:156`) | 44 | `IconButton` 48 |
| `GlassChip` (`common.dart:162`) | about 36 | `FilterChip` padded |
| Segments (`common.dart:206`) | 38 | `SegmentedButton` 48 |
| "See all" (`home_screen.dart:169`) | text-sized | `TextButton` 48 |
| "+ Add goal" (`trends_screen.dart:332`) | about 20 | `TextButton.icon` 48 |
| Drag handle (`routine_builder_screen.dart:416`) | 30 × 24 | 48 × 48 |

Most of these fix themselves through the standard-widget migration; Material buttons use `MaterialTapTargetSize.padded`.

**Semantics**
- Migrating to real buttons, `Card`, `SegmentedButton`, `Checkbox`, `ChoiceChip` and `NavigationBar` gives button, selected and checked roles. Today an InkWell has no button role (uxLog).
- Also:
  - announce PRs and rest-over,
  - chart labels,
  - demo image labels,
  - `EmptyState` gets an `actionIcon` parameter (today it always shows `Icons.add`, `common.dart:134`).

**Dynamic Type**
- The clamp goes from 1.3 to **2.0** (`app.dart:34-35`). Hero numerals keep their local `FittedBox`.
- Replace fixed 44 dp label boxes with the set `Table` or `IntrinsicColumnWidth` (`:806-823`).
- `HorizontalBars` labels size to their text.
- Above 1.5×, stat tiles and dock buttons stack.
- Test at 2.0 on a 360 × 640 surface.

**Reduced motion:** nav lens, the dock (no `AnimatedSize`), the demo loop and the rail all honour `disableAnimationsOf`.

**Tablet:** the 480 form cap, rail from 600 dp, the Home and Trends layouts above, the landscape session panel, the photo compare, and the builder two-pane.

**Performance:**
- Solid session cards.
- Each session card listens through `Selector<ActiveSessionController, …>` to its own item (`:422`).
- `RestTimerController` notifies only when `remainingSeconds` changes (`rest_timer_controller.dart:73-79`).
- No blur under the 92%-opaque sheets (`common.dart:370-377`).
- Viva demo: DevTools performance overlay before and after.

---

## 7. Concept placement matrix (every "no" and "partially" in lectures.json)

| # | Concept (status) | Placement | UX problem it fixes |
|---|---|---|---|
| 1 | Arrow `=>` shortcut (partial) | No change, already pervasive | n/a |
| 2 | Scaffold slots (partial) | `GlassScaffold.appBar / floatingActionButton(+Location) / drawer / endDrawer` | Prerequisite for 3, 14, 37 |
| 3 | AppBar (no) | Settings (Android), Library, Routine builder, Progress photos, Summary | Back and actions get standard placement and semantics |
| 4 | ElevatedButton / styleFrom (no) | `PrimaryButton` and `elevatedButtonTheme`: every Start, Log, Save | Button role and disabled state announced |
| 5 | `List<Map<String,Object>>` (partial) | `data/rpe_guide.dart` (RPE sheet, `active_session_screen.dart:731-760`) and `data/summary_bands.dart` | Data-driven copy |
| 6 | `.map().toList()` building widgets (partial) | Browse grid and filter chips: `...MuscleGroups.all.map((g) => …).toList()` | n/a |
| 7a | Checkbox (no) | `Checkbox.adaptive` in pick mode and set-table rows | Checked state announced; one-tap set check-off |
| 7b | Radio (no) | `RadioListTile.adaptive<LibrarySort>` sort sheet | Results are plain alphabetical today |
| 7c | Slider (no) | `Slider.adaptive`: default rest (Settings), weekly goal (Trends), photo overlay (P2) | 6 taps → 1 drag; the goal 0.4 crash becomes impossible |
| 7d | Chip (no) | FilterChip, ChoiceChip, ActionChip (§2) | Selected semantics, 48 dp |
| 7e | OutlinedButton (no) | `GlassButton`; Freeform; destructive actions | Destructive actions stop looking like the primary |
| 7f | ExpansionTile / Panel (no) | ExpansionTile: instructions, setup photo. ExpansionPanel skipped (redundant). | 24-step instructions bury the notes |
| 7g | SimpleDialog (no) | Photo source chooser (Android); CupertinoActionSheet on iOS | n/a |
| 7h | CircleAvatar (no) | `UserAvatar`, Drawer header | n/a |
| 8a | FilledButton (no) | `FilledButton.tonal`: header Finish, summary secondary actions | Three red CTAs on one screen |
| 8b | SegmentedButton (no) | Every `GlassSegmented`: auth, units, theme mode, history period, Trends range, setup | Selected state announced |
| 8c | NavigationBar (no) | `AppNavBar` | TalkBack tab bug |
| 8d | NavigationRail (partial) | `AppNavRail` from 600 dp, trailing avatar | Medium widths get the phone bar; no Settings on tablets |
| 8e | NavigationDrawer (no) | Skipped: `Drawer` + `ListTile` (Lecture 5) instead | n/a |
| 8f | SearchBar (no) | Library search | n/a |
| 8g | Badge (no) | Skipped (UX round 2): the workout-in-progress bar says a workout is unfinished on every tab | n/a |
| 8h | MenuAnchor (no) | Skipped: `PopupMenuButton` already correct | n/a |
| 8i | DropdownMenu (no) | Goal exercise picker with `enableFilter` | 866-item unsearchable dropdown |
| 8j | CarouselView (no) | Home "Your routines" | No way to start another routine from Home |
| 9 | DevTools (partial) | Viva: Widget Inspector and perf overlay on the session (blur before/after) | n/a |
| 10 | Card (no) | `GlassPanel` built on Card | n/a |
| 11 | Callback to stateful parent (partial) | Set table `onCheck(row)`, stepper `onChanged`; viva: stores are lifted state | n/a |
| 12 | DatabaseHelper singleton (partial) | `static DatabaseHelper? _instance; factory DatabaseHelper() => _instance ?? (throw StateError('open() first'));` set in `open()`, cleared in `close()` | n/a (concept visibility) |
| 13 | AppBar actions `IconButton(Icons.add)` (partial) | Library AppBar "New exercise"; iOS Routines header "+" | n/a |
| 14 | FAB + location (no) | Routines tab FAB.extended (`endFloat`, Android only); Progress photos | One-handed create |
| 15 | SQLite settings table (no) | **Not added** (tension 2); viva explanation | n/a |
| 16 | showDatePicker + `.then` (no) | Session "Change date"; progress photo batch date | Wrong-day logs can't be fixed today |
| 17 | MediaQuery fractional sizing (partial) | Rest sheet ring (0.25 h), summary hero (0.12 h), welcome hero (0.14 h) | Glanceable from the bench |
| 18 | Slider.adaptive (no) | See 7c | n/a |
| 19 | Icons.adaptive (no) | `arrow_back` (AppBar/back), `more` (routine and goal menus) | Platform-correct glyphs |
| 20 | NavigationRail medium (partial) | See 8d | n/a |
| 21 | Platform.isIOS (partial) | `AppPlatform.isIOS => debugIsIOS ?? (!kIsWeb && Platform.isIOS)` in `utils/app_platform.dart`: FAB vs header "+", Settings scaffold, nav icons, chooser, route type | Platform conventions |
| 22 | OrientationBuilder (no) | Tablet session side panel; Trends Lifts; photo compare | Landscape tablets waste space |
| 23 | CupertinoPageScaffold / NavigationBar (no) | iOS Settings | Native iOS chrome that keeps the blur |
| 24 | Custom adaptive widget (partial) | `widgets/adaptive.dart`: `AdaptiveTextButton` (CupertinoButton / TextButton) for "Keep going" and dialog actions | n/a |
| 25 | CupertinoIcons (no) | `AppIcons` (nav on iOS) | n/a |
| 26 | WidgetsBindingObserver (no) | Active session (schedule on pause, cancel on resume); Settings permission re-check | Duplicate alerts; stale permission state |
| 27 | GridView.count (no) | Browse-by-muscle grid; photo grid (`GridView.builder`); History heatmap (P2) | Library has no entry point for beginners |
| 28 | CupertinoPageRoute (partial) | `adaptiveFullscreenRoute()` for the session on iOS | n/a |
| 29 | Named routes (no) | `app_routes.dart` table, `initialRoute: '/'` | n/a |
| 30 | pushNamed + arguments + ModalRoute (no) | `/routine-builder {'routine'}`, `/library {'pickMode','alreadyAdded'}` (returns a list), `/workout-summary {'sessionId'}` | n/a |
| 31 | go_router (no) | **Not adopted**; named routes cover the course | n/a |
| 32 | Image.network (no) | First-view demo fallback | Spinner becomes progressive display |
| 33 | Image.asset (no) | Muscle grid art, app mark in the Drawer | n/a |
| 34 | Card + RoundedRectangleBorder + InkWell (partial) | `GlassPanel` | n/a |
| 35 | TabBar / DefaultTabController (no) | Routines \| Exercises; Trends Overview \| Lifts \| Goals | Hidden library; Goals at the bottom |
| 36 | BottomNavigationBar pattern (partial) | `NavigationBar` (index plus `onDestinationSelected`, same pattern) | n/a |
| 37 | Drawer + ListTile (no) | `MainDrawer` (endDrawer) | Secondary destinations |
| 38 | Prefs loaded in initState (partial) | `_NotificationStatus` initState → async → setState; point to `settings_screen.dart:395-412` | n/a |
| 39 | Hive setup (no) | `main.dart`: `await Hive.initFlutter(); await Hive.openBox('favorites'); await Hive.openBox('progress_photos');` | n/a |
| 40 | Hive CRUD, Maps, epoch ms (no) | `FavoritesStore`, `ProgressPhotoStore` | n/a |
| 41 | ValueListenableBuilder (no) | Library rows, details-sheet star, photo grid | Instant star sync across 3 views |
| 42 | Image path in Hive (partial) | `progress_photos.imagePath`; machine photos stay in SQLite | n/a |
| 43 | pickMultiImage / front camera (no) | Progress photos | n/a |
| 44 | AlertDialog form + FAB.extended (partial) | FAB.extended on Routines; AlertDialog forms already exist | n/a |
| 45 | Lab 2 `List<Map>` (partial) | See 5 | n/a |
| 46 | Weighted score → % (partial) | `WorkoutScore` | n/a |
| 47 | Threshold result screen (no) | `WorkoutSummaryScreen` | Finish ends in a SnackBar today |
| 48 | Restart / reset (partial) | Summary "Done" goes back to `/` | n/a |
| 49 | App bar title (partial) | AppBar titles (3) | n/a |
| 50 | FAB shape (no) | `RoundedRectangleBorder(AppRadii.md)` through the theme | Matches the plate CTA |
| 51 | Dark/light toggle (no) | §3 ThemeMode `SegmentedButton` | Dead switch |
| 52 | App icon (no) | §8 | Default Flutter logo |
| 53 | App name (yes; pubspec) | `description: "Offline-first strength training logger (CSEN 1114, GUC)"` | n/a |

**Why Hive for favorites, honestly:** an `exercises.is_favorite` column would also work. Favorites go to Hive because they are a device-local set of IDs with no joins, and `box.listenable()` updates three views at once with no store plumbing. Orphans are pruned at startup: `favorites.prune(library.byId.keys)` after `library.load()`. Progress photos are standalone documents with no foreign keys, which is a perfect Hive fit. Nothing relational goes into Hive.

---

## 8. Data and storage changes

**SQLite: migration key 4**, or the next free key if `set_rest_seconds` (v4) lands first. Append it to `migrations`, and also update `schema` (the CREATE TABLE list is kept in sync by hand).

```sql
ALTER TABLE routines ADD COLUMN position INTEGER NOT NULL DEFAULT 0 CHECK (position >= 0);
-- backfill in created_at order without window functions (older Android SQLite)
UPDATE routines SET position = (SELECT COUNT(*) FROM routines r2
  WHERE r2.created_at < routines.created_at
     OR (r2.created_at = routines.created_at AND r2.id < routines.id));
```

- `Routine` gets `position` in `toMap` and `fromMap`.
- `RoutineRepository.getAll` changes to `orderBy: 'position ASC, created_at ASC'`.
- New routines get `MAX(position)+1`, set in `RoutineStore`.
- `save()` keeps updating only `name`, so position survives edits.
- New `RoutineRepository.reorder(List<String> ids)`: one transaction, a batch of updates.
- `exercises.level/category/mechanic` (library filters) is owned by the levels/library doc. This doc only consumes it, and the Browse grid works without it.

**SessionRepository additions:**
- `moveSession(String id, DateTime newDate)`:
  ```sql
  UPDATE workout_sessions SET finished_at = finished_at + (? - date), date = ? WHERE id = ? AND finished_at IS NOT NULL
  ```
  SQLite evaluates SET expressions against the old row, so the duration is kept.
- `updateSet` already exists and is reused for RPE on the last set.

**Hive** (pure Dart, no TypeAdapters, so no `build_runner`):
- `favorites`: key `exerciseId` → `{'addedAt': int ms}`.
- `progress_photos`: key uuid → `{'imagePath': 'progress/<epochMs>.jpg', 'takenAt': int ms, 'weightKg': double?, 'note': String?}`.
- Reads return `Map<dynamic, dynamic>`. Convert with `Map<String, Object?>.from(...)`.
- Device-wide, like all current data; no table has a `user_id` (`database_helper.dart:99`).

**SharedPreferences:**
- `settings.themeMode` (`'dark'` default),
- `settings.highContrast` (P2, false),
- `settings.barWeightKg` (P2, 20).

**Assets and icon:**
- `assets/images/muscles/{chest,back,legs,shoulders,arms,core,favorites,custom}.webp`, with 2.0x and 3.0x variants. Cropped from free-exercise-db frames (The Unlicense, per `tool/import_exercises.py:1,62`) or drawn by the student.
- `assets/icon/app_icon.png` (1024², no alpha), `app_icon_foreground.png` (plate within the 66% safe zone), `app_icon_monochrome.png`.
- Artwork: a red competition plate face on graphite `#1E2124`.
- `pubspec.yaml`:
  ```yaml
  flutter_launcher_icons:
    image_path: assets/icon/app_icon.png
    remove_alpha_ios: true
    adaptive_icon_background: "#1E2124"
    adaptive_icon_foreground: assets/icon/app_icon_foreground.png
    adaptive_icon_monochrome: assets/icon/app_icon_monochrome.png
  ```
  Run `dart run flutter_launcher_icons`. Check whether 0.14.4 supports iOS dark/tinted variants; if not, add them in Xcode's AppIcon set.
- Add `android/app/src/main/res/drawable/ic_stat_rest.xml` (a white hourglass vector) and point `AndroidInitializationSettings` at it.

---

## 9. File plan

**New files:**
- `lib/app_routes.dart`
- `lib/utils/app_platform.dart`
- `lib/widgets/adaptive.dart` (AdaptiveTextButton, AppIcons, `adaptiveFullscreenRoute`, `showAdaptiveChooser`)
- `lib/widgets/app_nav.dart` (AppNavBar, AppNavRail; replaces `glass_nav_bar.dart`, keeps `navClearance`)
- `lib/widgets/main_drawer.dart`
- `lib/widgets/muscle_grid.dart`
- `lib/widgets/set_table.dart`
- `lib/widgets/rest_dock.dart`
- `lib/screens/workout_summary_screen.dart`
- `lib/screens/progress_photos_screen.dart`
- `lib/screens/setup_screen.dart` (with the onboarding doc)
- `lib/screens/exercise_library_view.dart`
- `lib/state/favorites_store.dart`
- `lib/state/progress_photo_store.dart`
- `lib/services/routine_rotation.dart`
- `lib/services/workout_score.dart`
- `lib/data/rpe_guide.dart`
- `lib/data/summary_bands.dart`
- the assets listed in §8

**Changed files:**
- `app.dart`, `main.dart`
- `theme/app_palette.dart`, `theme/app_theme.dart`
- `widgets/glass.dart`, `widgets/buttons.dart`, `widgets/common.dart`
- `widgets/exercise_details_sheet.dart`, `widgets/exercise_demo.dart`, `widgets/session_tile.dart`
- all 11 screens
- `state/settings_controller.dart`, `state/rest_timer_controller.dart` (`onBackground`/`onForeground`, `nextLabel`, `overtimeSeconds`; owned jointly with the rest-timer doc)
- `services/photo_service.dart` (`saveProgressPhoto`), `services/rest_alert_service.dart`
- `db/database_helper.dart`, `db/repositories/routine_repository.dart`, `db/repositories/session_repository.dart`
- `models/routine.dart`
- `pubspec.yaml` (hive, hive_flutter, flutter_launcher_icons, assets, description)
- `ios/Runner/Info.plist` (permission copy)

---

## 10. Tests to add (current: 36)

1. `test/theme/contrast_test.dart`: a pure-Dart WCAG luminance function. For every preset in both brightnesses, assert:
   - text tokens ≥ 4.5:1 on base, card and strong,
   - `controlBorder` and `navSelected` ≥ 3:1,
   - white on `primary` ≥ 4.5:1.
2. `test/a11y/guidelines_test.dart`: pump Home, Routines (both sub-tabs), Library pick mode, ActiveSession (fake repo), Trends, Settings and Summary in dark and light, and check:
   - `meetsGuideline(androidTapTargetGuideline)`,
   - `iOSTapTargetGuideline`,
   - `labeledTapTargetGuideline`,
   - `textContrastGuideline`.
3. `test/a11y/text_scale_test.dart`: `TextScaler.linear(2.0)` on a 360 × 640 surface for the same screens; `tester.takeException()` is null (no overflow).
4. `test/nav/navigation_test.dart`:
   - a semantics tap on 'Trends' selects index 3 for both bar and rail;
   - rail shows at 600 dp, bar at 599;
   - the workout-in-progress bar (no Badge, UX round 2) with an in-progress session;
   - endDrawer opens from the avatar and edge drag is disabled.
5. `test/nav/routes_test.dart`:
   - `pushNamed('/routine-builder', arguments: {'routine': r})` shows "Edit routine" with the name filled;
   - `/library` pick mode returns the selected list;
   - an unknown route lands on `/`.
6. `test/platform/adaptive_test.dart`: with `AppPlatform.debugIsIOS = true` and `debugDefaultTargetPlatformOverride = iOS`:
   - Routines has no FAB and a header "+";
   - Settings uses `CupertinoPageScaffold` and SnackBars work;
   - nav icons are `CupertinoIcons`.
   - The Android variant is the inverse.
7. `test/state/theme_mode_test.dart`: persistence of `settings.themeMode`, `MaterialApp` switching, and overlay style brightness.
8. `test/state/favorites_store_test.dart`: `Hive.init(tempDir)` (not `initFlutter`); toggle, `ValueListenableBuilder` rebuild, Favorites chip filter, `prune`; tearDown `Hive.deleteFromDisk()`.
9. `test/state/progress_photo_store_test.dart`: add (relative path), delete removes file and entry, a missing file is tolerated.
10. `test/services/routine_rotation_test.dart`: PPL rotation, the 20 h skip, freeform last, empty routines, never-done first.
11. `test/services/workout_score_test.dart`: weighted %, bodyweight (reps-based), single-side ×2, the 1.5 cap, band edges 49/50/74/75/99/100, PR badge.
12. `test/db/migration_test.dart` (extend): a v3 fixture → v4 backfills `position` in `created_at` order, with ties broken by id; fresh-install schema matches.
13. `test/db/session_move_test.dart`: `moveSession` keeps the duration, ignores in-progress sessions, and regroups history weeks.
14. `test/state/rest_lifecycle_test.dart`: fake `RestAlerts` + `fake_async`:
    - `onBackground` schedules the remaining time;
    - `onForeground` cancels;
    - rest that ended in the background sends no haptic;
    - −15 to 0 cancels (the `rest_timer_controller.dart:66` fix).
15. `test/screens/active_session_test.dart` (widget):
    - the Log button's position doesn't change after logging 3 sets (`tester.getTopLeft`);
    - RPE from the dock lands on the last set;
    - weight dialog select-all: typing 60 yields 60;
    - a Finish failure keeps the screen usable.
16. `test/widget_test.dart` (update): Welcome → Auth still passes against `SegmentedButton` (it uses text finders); update it if guest mode lands.

---

## 11. Before/after screenshot plan

**Prep**
- `git init`, commit, tag `before-ux`. Capture the **before** set from that tag before any edit.
- Capture **after** at the end of each phase.
- The demo data is relative to "now" (`demo_seeder.dart:30`), so capture before and after on the same weekday so "This week" numbers are comparable.
- Fresh seed: uninstall, then `flutter run --dart-define=DEMO_DATA=true -d <id>`. Per the README, use `flutter run -d` on iOS simulators, not `build ios --simulator`.
- Name files `docs/screens/{before,after}/{device}_{screen}_{dark|light}[_x2].png`.
- Retire the mislabelled `pixel7_trends.png` and `promax_home.png`.

**Devices (existing ones are reused for continuity)**

| Key | Device | Size | Class |
|---|---|---|---|
| `android_small` | Android emulator 720 × 1280 @ 320 dpi | 360 × 640 dp | small phone |
| `se` | iPhone SE (3rd gen) | 375 × 667 pt | small phone |
| `pixel7` | Pixel 7 | 411 × 914 dp | large phone |
| `promax` | iPhone 17 Pro Max | 440 × 956 pt | large phone |
| `android_tab_p` / `android_tab_l` | Android tablet | 800 × 1280 / 1280 × 800 dp | medium / expanded |
| `ipad_p` / `ipad_l` | iPad Pro 13" | 1032 × 1376 pt | expanded |

**Shots** (before = current code; "after only" = new screens)

| # | Screen and state | Devices | Shows |
|---|---|---|---|
| 1 | Home, dark | all 8 | Up next, carousel, contrast, rail at 800 dp |
| 2 | Home, light | `android_small`, `se`, `ipad_p` | ThemeMode |
| 3 | Active session idle, then resting at set 2 | `android_small`, `se`, `pixel7`, `promax` | Set table, dock, single rest value, fixed Log button |
| 4 | Active session, landscape | `ipad_l`, `android_tab_l` | OrientationBuilder side panel |
| 5 | Leave sheet and Discard dialog | `android_small`, `se` | Danger vs primary separation |
| 6 | Workout summary (after only) | `android_small`, `se`, `ipad_p` | Lab 2 result screen |
| 7 | Routines tab with FAB vs header "+" | `android_small` vs `se` | Platform check |
| 8 | Exercises tab browse grid, Favorites filter | `android_small`, `promax`, `ipad_p` | GridView, Image.asset, Hive |
| 9 | Library pick mode with 2 checked | `android_small`, `se` | Checkbox.adaptive (Material vs Cupertino) |
| 10 | Exercise details sheet (instructions collapsed and expanded) | `pixel7`, `se` | ExpansionTile, star |
| 11 | Trends Overview, Lifts, Goals tabs | `android_small` | TabBar |
| 12 | Trends dashboard | `ipad_p`, `android_tab_l` | Wrap gap fixed, MMMd labels |
| 13 | History list, session detail, date picker open | `pixel7`, `se` | showDatePicker |
| 14 | Settings, dark and light | `pixel7` (AppBar) vs `promax` (Cupertino) | Adaptive scaffold, theme toggle, Slider |
| 15 | Drawer open | `android_small`, `ipad_p` (from rail) | Drawer |
| 16 | Progress photos grid and compare (portrait, landscape) (after only) | `pixel7`, `ipad_l` | Hive photos, front camera, Slider overlay |
| 17 | Welcome and Setup | `android_small`, `se`, `ipad_p` | Onboarding length, 480 cap |
| 18 | Home and Active session at large text | `android_small`, `se` | Before capped at 130%, after at 200% |
| 19 | Launcher icon (and Android themed icon) | `pixel7`, `promax` | App icon |

**Commands**

| Purpose | Android | iOS |
|---|---|---|
| Capture | `adb -s <id> exec-out screencap -p > <file>` | `xcrun simctl io booted screenshot <file>` |
| Status bar 9:41 | `adb shell settings put global sysui_demo_allowed 1 && adb shell am broadcast -a com.android.systemui.demo -e command clock -e hhmm 0941` | `xcrun simctl status_bar booted override --time 9:41 --batteryState charged --batteryLevel 100` |
| Text 200% (shot 18) | `adb shell settings put system font_scale 2.0` | `xcrun simctl ui booted content_size accessibility-large` (about 194%) |
| Theme | `adb shell cmd uimode night yes\|no` | `xcrun simctl ui booted appearance dark\|light` |

Reset afterwards: font scale 1.0 and content size `large`.

---

## 12. Sequencing, risks, interfaces

**Order**
- **A. Foundation, no visible redesign (P0 items in this phase):**
  - tokens and contrast,
  - bodyMedium fix,
  - standard-widget migration behind the same look,
  - GlassScaffold slots,
  - named routes,
  - AppPlatform,
  - text clamp 2.0,
  - tests 1-5.
- **B. IA:** nav bar and rail, Drawer, Routines TabBar + Exercises + Hive favorites, Up next + carousel + migration, FAB, Settings (Cupertino, ThemeMode, Slider).
- **C. Logging:** set table + Checkbox, rest dock, lifecycle, summary, Change date.
- **D. The rest:** Trends tabs and charts, History, progress photos, app icon, Image.asset/network, orientation.

**Risks and open questions**
1. The set-table logging card is the largest change. Validate it with 3 gym users before Phase C is merged. The 1-tap / 2-tap counts are checked in test 15.
2. `AppLifecycleState` under the hand-written UIScene host is unverified. Log the states on a real iPhone. If `paused` doesn't arrive, keep up-front scheduling and use the observer only for cancel and refresh.
3. A light glass theme needs visual tuning. That's why the default stays dark.
4. Image.network on first view fetches each frame twice (once by Flutter, once by DemoService), about 2 × 2 frames per exercise, first view only.
5. `CupertinoPageScaffold` needs a nested transparent `Scaffold` (for Material and SnackBars). `NavigationBar` needs `removeBottom` padding. endDrawer drag must stay disabled on Android.
6. `Platform.isIOS` is false in host tests, so the `AppPlatform.debugIsIOS` seam is mandatory.

**Interfaces with the other design docs**
- **Logging / prefill:** provides previous sets per exercise and PR baselines from finished sessions only.
- **Rest timer:** per-set rest (v4), exact-alarm policy, permission pre-prompt, no rest after the last set. The dock consumes its API.
- **Levels / onboarding:** Setup questions, starter routines, level-gated blocks (dock RPE row, plate loadout, e1RM wording).
- **Data:** Export / Delete in Settings › Data.
- **Monetization:** no paywall anywhere in onboarding or the logging loop. A future "Pro" entry goes only in the Drawer.