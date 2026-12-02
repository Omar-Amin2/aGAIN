---
name: AGAIN Plate Room (Competition Dark)
colors:
  background: '#16171A'
  on-background: '#F2F1EC'
  surface: '#16171A'
  surface-dim: '#121315'
  surface-bright: '#2B2E33'
  surface-variant: '#2B2C2F'
  surface-container-lowest: '#121315'
  surface-container-low: '#1E1F23'
  surface-container: '#2B2C2F'
  surface-container-high: '#343538'
  surface-container-highest: '#3E3E41'
  on-surface: '#F2F1EC'
  on-surface-variant: '#BEBEB9'
  inverse-surface: '#ECEAE4'
  inverse-on-surface: '#17191C'
  outline: '#737476'
  outline-variant: '#535356'
  surface-tint: '#CC3338'
  primary: '#CC3338'
  on-primary: '#FFFFFF'
  primary-container: '#4A1E21'
  on-primary-container: '#FFA9AB'
  inverse-primary: '#E0393E'
  secondary: '#F2C230'
  on-secondary: '#17191C'
  secondary-container: '#3E3E41'
  on-secondary-container: '#F2F1EC'
  tertiary: '#2F6FD6'
  on-tertiary: '#FFFFFF'
  tertiary-container: '#1C2F4D'
  on-tertiary-container: '#8AB4F8'
  error: '#E0393E'
  on-error: '#FFFFFF'
  error-container: '#4A1E21'
  on-error-container: '#FF8A8C'
  primary-fixed: '#FCE3E3'
  primary-fixed-dim: '#FFA9AB'
  on-primary-fixed: '#4A1E21'
  on-primary-fixed-variant: '#9B1B20'
  secondary-fixed: '#FDF1C7'
  secondary-fixed-dim: '#F2C230'
  on-secondary-fixed: '#17191C'
  on-secondary-fixed-variant: '#7A5C00'
  tertiary-fixed: '#D7E6FF'
  tertiary-fixed-dim: '#8AB4F8'
  on-tertiary-fixed: '#11223E'
  on-tertiary-fixed-variant: '#1F5BBF'
typography:
  display-lg:
    fontFamily: Big Shoulders Display
    fontSize: 64px
    fontWeight: '800'
    lineHeight: 60px
    letterSpacing: 0.01em
  headline-lg:
    fontFamily: Big Shoulders Display
    fontSize: 44px
    fontWeight: '800'
    lineHeight: 46px
    letterSpacing: 0.01em
  headline-md:
    fontFamily: Big Shoulders Display
    fontSize: 38px
    fontWeight: '800'
    lineHeight: 40px
    letterSpacing: 0.01em
  headline-sm:
    fontFamily: Big Shoulders Display
    fontSize: 30px
    fontWeight: '800'
    lineHeight: 32px
    letterSpacing: 0.01em
  title-lg:
    fontFamily: Big Shoulders Display
    fontSize: 26px
    fontWeight: '800'
    lineHeight: 28px
    letterSpacing: 0.01em
  section-label:
    fontFamily: Big Shoulders Display
    fontSize: 22px
    fontWeight: '800'
    lineHeight: 24px
    letterSpacing: 0.01em
  stat-xl:
    fontFamily: Big Shoulders Display
    fontSize: 40px
    fontWeight: '800'
    lineHeight: 40px
    letterSpacing: '0'
  stat-md:
    fontFamily: Big Shoulders Display
    fontSize: 30px
    fontWeight: '800'
    lineHeight: 30px
    letterSpacing: '0'
  title-md:
    fontFamily: Barlow
    fontSize: 16px
    fontWeight: '600'
    lineHeight: 22px
    letterSpacing: '0'
  body-lg:
    fontFamily: Barlow
    fontSize: 17px
    fontWeight: '400'
    lineHeight: 24px
    letterSpacing: '0'
  body-base:
    fontFamily: Barlow
    fontSize: 14px
    fontWeight: '400'
    lineHeight: 20px
    letterSpacing: '0'
  body-bold:
    fontFamily: Barlow
    fontSize: 15px
    fontWeight: '700'
    lineHeight: 20px
    letterSpacing: '0'
  label-caps:
    fontFamily: Barlow
    fontSize: 11.5px
    fontWeight: '700'
    lineHeight: 16px
    letterSpacing: 0.04em
rounded:
  sm: 10px
  DEFAULT: 14px
  md: 14px
  lg: 20px
  full: 9999px
spacing:
  unit: 4px
  xs: 4px
  sm: 8px
  md: 12px
  lg: 16px
  xl: 24px
  xxl: 32px
  gutter: 16px
  card-inset: 16px
---

# Design System: AGAIN — Plate Room (Competition Dark)
**Project ID:** `5401354585044255235`

## 1. Visual Theme & Atmosphere

**AGAIN** is an offline-first strength training logger whose visual identity—"Plate Room"—is drawn directly from a competition weightlifting hall. Rather than soft wellness pastels or generic fitness neons, the app pairs a disciplined matte graphite canvas with IWF competition bumper-plate colors, tactile rubber edges, and frosted translucent glass chrome. Every pixel is built for rapid, one-handed, mid-set legibility under harsh gym lighting: large condensed numerals read at a glance from arm's length, controls sit inside generous 48–54 px hit targets, and the interface stays calm and focused while you lift.

Depth is achieved through light and translucency rather than muddy drop shadows. Cards and navigation capsules float over an atmospheric **Plate Face** backdrop—a giant matte competition bumper plate subtly embossed into the top-right corner of the graphite wall with recessed concentric rings and arched "20 KG / COMPETITION" rim lettering. Frosted glass panels catch a whisper-soft top-edge light sheen and crisp hairline rim, while primary action buttons ground the screen with a physical 3 px darker rubber-plate lower lip.

## 2. Color Palette & Roles

### Primary Foundation
- **Matte Graphite** (`#16171A`) — Root canvas and scaffold backdrop behind every screen, warm-neutral dark slate rather than pure OLED black so recessed embossed textures and glass edges remain visible.
- **Deep Iron** (`#121315`) — Lowest-elevation backdrop and inner plate shadow grooves.
- **Frosted Charcoal Glass** (`#2B2C2F`, rendered as `rgba(255, 255, 255, 0.09)` over Matte Graphite with backdrop blur) — Default card and container surface (`GlassPanel`, workout exercise cards).
- **Highlighted Glass** (`#3E3E41`, rendered as `rgba(255, 255, 255, 0.17)` over Matte Graphite) — Active tab lens, selected segmented-control pills, tonal buttons, dialogs, and menus.
- **Alternating Row Slate** (`#343538`) — Subtle zebra-striping shade for every second pending row inside active set tables.
- **Hairline Glass Rim** (`rgba(255, 255, 255, 0.26)` / `#535356`) — 1 px decorative panel borders and hairline dividers.
- **Tactile Control Outline** (`rgba(255, 255, 255, 0.40)` / `#737476`) — High-contrast 3:1 borders on interactive inputs, chips, steppers, and outlined buttons.

### Accent & Interactive (IWF Competition Bumper Plate System)
- **Competition 25 kg CTA Red** (`#CC3338`) — Primary action fills ("Start workout", "Log set", "Save", "Get started"), active tab icons, and user avatar medallions. Tuned slightly deeper than raw plate red to guarantee ≥ 5:1 contrast under crisp white (`#FFFFFF`) labels.
- **Competition 25 kg Plate Red** (`#E0393E`) — True bumper-plate red reserved for the "GAIN" letters of the `AGAIN` wordmark, Chest muscle tags, 25 kg barbell plates, and destructive swipe fills.
- **Competition 15 kg Plate Yellow** (`#F2C230`) — Primary accent for progress rings, active rest countdown numerals, personal record medals, warm-up set `W` markers, focused set row 3 px left rail, selected chip and background-swatch outlines, chart highlights, Settings category icons, feature-list checkmarks, loading spinners, and inline text/value links ("See all", "Change", "How it progresses", "Copy", "Phone's default").
- **Competition 20 kg Plate Blue** (`#2F6FD6`) / **Sky Drop-Set Blue** (`#8AB4F8`) — Back muscle tags, 20 kg barbell plates, and drop-set `D` indicators (lightened to `#8AB4F8` for ≥ 5:1 legibility as text on dark cards).
- **Competition 10 kg Plate Green** (`#2EA35C`) / **Met-Target Emerald** (`#5BC98A`) — Shoulders muscle tags, 10 kg plates, logged-set checkmarks, 16% green tinted completed set rows, active toggle switches (`Switch` track with white thumb), goal-achieved badges, and positive trend deltas.
- **Competition 5 kg Plate White** (`#ECEBE6`) & **Olympic Steel** (`#9AA1A8`) — Arms and Core/barbell sleeve hardware, collars, and change plates.

### Typography & Text Hierarchy
- **Chalk Off-White** (`#F2F1EC`) — Primary headlines, exercise names, logged numerals, and active labels (≥ 14:1 contrast on Matte Graphite).
- **Muted Chalk** (`rgba(242, 241, 236, 0.76)` / `#BEBEB9`) — Subtitles, dates, secondary metadata, exercise preview lists, and inactive icons.
- **Dusty Chalk** (`rgba(242, 241, 236, 0.62)` / `#A1A09D`) — Helper captions, set counts, column headers, and barbell captions.
- **Dimmed Chalk** (`rgba(242, 241, 236, 0.38)` / `#69696A`) — Disabled controls and placeholder states.

### Functional States
- **Success / Logged** — Competition Green (`#2EA35C`) solid checkmarks and 16% tinted completed set rows; Met-Target Emerald (`#5BC98A`) for inline status text.
- **Danger / Destructive** — Coral Alert (`#FF8A8C`) for destructive text buttons, delete icons, and form validation errors; Plate Red (`#E0393E`) for swipe-to-delete backgrounds.
- **Warning / Personal Record / Warm-Up** — Competition Yellow (`#F2C230`) for plateau warnings, "Check" import badges, PR trophies, and warm-up indicators.
- **PRO Tag Surface** — Deep Burgundy Tint (`#4A1E21`) fill with Soft Crimson Text (`#FFA9AB`) and translucent 25 kg red edge.
- **Superset Rail Palette** — Six high-contrast light pastel rails paired with group letters (`A–F`): Lavender (`#C5A8FF`), Teal (`#5FD8CB`), Amber (`#FFB86B`), Rose (`#FF8FC4`), Ice Blue (`#9CC9FF`), and Lime (`#D7E36A`).

## 3. Typography Rules

### Hierarchy & Weights
- **Display & Numerals — `Big Shoulders Display` (Bold 700, ExtraBold 800):** A tall, condensed, industrial signage typeface echoing stamped lettering on competition barbell plates. Used for screen titles, hero routine names, section headers, and every prominent stat, weight, rep count, and timer readout. All numerals enforce tabular lining figures (`tabular-nums`) so live timers and steppers never jitter.
  - Brand Wordmark (`AGAIN`): `64 px` ExtraBold, tight `0.92` line-height (`A` in Chalk Off-White, `GAIN` in Plate Red).
  - Hero / Routine Display (`headline-lg` / `headline-md`): `38–44 px` ExtraBold, `1.05` line-height.
  - Sub-Headlines & AppBar Titles (`headline-sm` / `title-lg`): `26–30 px` ExtraBold.
  - Section Headers (`SectionLabel`): `22 px` ExtraBold.
  - Large Metrics & Countdown Numerals: `30–40 px` ExtraBold (`96 px` for Workout Summary completion score hero).
- **Functional UI & Body Copy — `Barlow` (Regular 400, Medium 500, SemiBold 600, Bold 700):** A clean, slightly squared humanist-grotesk sans-serif that pairs naturally with Big Shoulders' vertical geometry while staying effortlessly scannable at small sizes.
  - Card & Exercise Titles (`title-md` / `body-bold`): `15–17 px` SemiBold/Bold.
  - Body Copy (`body-base` / `body-lg`): `14–17 px` Regular, `1.4` line-height.
  - Table Column Headers & Micro Labels (`label-caps`): `11.5–12.5 px` Bold uppercase (`SET`, `PREVIOUS`, `KG`, `REPS`) with subtle positive tracking.

### Spacing Principles
- Display titles use tight vertical line-height (`1.0–1.05`) so stacked headers and hero numbers feel punchy and sculptural, while body paragraphs breathe at `1.35–1.4` line-height.
- Headings placed outside cards are indented by the exact `16 px` card-inset value so every headline and card text line shares one crisp vertical alignment rail.

## 4. Component Stylings

### Buttons
- **Primary Action (`PrimaryButton`):** Full-width solid Competition CTA Red (`#CC3338`) fill, `54 px` height, medium-rounded corners (`14 px` radius), crisp white `17 px` Bold label with optional leading icon, and a signature **3 px darker translucent bottom lip** (`rgba(0,0,0,0.25)`) resembling the beveled rim of a rubber bumper plate. Zero drop shadow.
- **Secondary Glass Action (`GlassButton`):** Frosted translucent fill (`rgba(255,255,255,0.09)` with backdrop blur), `48 px` height, `14 px` corner radius, 1 px hairline glass border, Chalk Off-White `15 px` SemiBold label (or Competition Yellow `#F2C230` text/icon for emphasized permission and utility actions such as "Allow" or "Open settings").
- **Round Glass Icon Button (`GlassIconButton`):** `44 px` circular frosted glass disc (inside a 48 px tap target) with 1 px hairline border, used for top-level and modal header actions (settings gear, add `+`, timer, workout minimize). Standard pushed-screen AppBars instead use a **transparent bar** over the Plate Face backdrop with a plain borderless Chalk Off-White back arrow (`←`) and left-aligned `26 px` ExtraBold title, transitioning to opaque `#2B2C2F` when scrolled under.
- **Inline Text Actions:** Bold Competition Yellow (`#F2C230`) labels ("See all", "Change", "See trends", "How it progresses", "Copy") with no box fill.

### Cards & Frosted Glass Panels (`GlassPanel`)
- Generously rounded corners (`20 px` radius for primary panels, `14 px` radius for compact stat tiles, session rows, and workout exercise cards).
- Translucent charcoal glass fill (`rgba(255,255,255,0.09)`) with heavy frosted blur + saturation boost (`blur(24px) saturate(180%)`), a crisp 1 px translucent white rim (`rgba(255,255,255,0.26)`), and a subtle top-edge inner linear sheen (`rgba(255,255,255,0.07)` fading down) that implies overhead gym light catching glass—no outer box shadow.
- High-frequency workout exercise cards use opaque blended charcoal (`#2B2C2F`) with the same 1 px hairline rim for butter-smooth 120 fps scrolling.

### Floating "Liquid Glass" Navigation Bar (`GlassNavBar`)
- A floating pill-shaped (`9999 px` radius) frosted glass capsule (`64 px` tall, max width `520 px`, `16 px` horizontal inset above the home indicator) hovering over scrolling content with a tight outer dark halo (`rgba(0,0,0,0.35)`, 14 px blur).
- Houses 3 equal destinations: **Home**, **Routines**, and **Progress**.
- The active tab sits inside an inset highlighted-glass pill (`rgba(255,255,255,0.17)` + 1 px rim); the active icon glows in Competition Red (`#CC3338`) while its `11 px` Bold label stays crisp Chalk Off-White (`#F2F1EC`).

### Inputs, Chips, Toggles & Segmented Controls
- **Text Inputs & Search Bar:** Frosted glass fill (`#2B2C2F`), `10 px` corner radius for form fields (`14 px` for search bar), `1 px` Tactile Control Outline (`rgba(255,255,255,0.40)`), floating notched outline labels in Muted Chalk, shifting to a bright Competition Yellow (`#F2C230`) focus ring when active.
- **Filter & Effort Chips (`GlassChip`):** Full pill shape (`9999 px`), `36 px` visual height inside `48 px` touch target; selected chips fill with Highlighted Glass and an accent yellow border (`rgba(242,194,48,0.70)`).
- **Segmented Controls (`GlassSegmented`):** Outer `14 px` rounded glass track containing `10 px` rounded inset active pills with Highlighted Glass fill and a crisp `1.5 px` semi-opaque white rim.
- **Toggle Switches & Radios:** Active switches use a Competition Green (`#2EA35C`) pill track with a white circular thumb; radio buttons inside glass settings panels use Muted Chalk circular outlines that fill with Competition Yellow when selected.

### Domain-Specific Components
- **Active Workout Set Table (`SetTable`) & Set Dock (`SetDock`):**
  - Clean 5-column tabular grid (`SET | PREVIOUS | KG | REPS | ✓`) with 48 px rows, alternating slate stripes, a 3 px vertical yellow rail marking the active set, green tinted logged rows with solid emerald checkboxes, and inline warm-up (`W`) / drop (`D`) / PR medal markers.
  - Docked frosted glass bottom deck stacking: (1) an optional `RestTimerBar` with a 3 px yellow progress strip along its top edge, `40 px` yellow countdown numeral, next-set caption, and `−15` / `+15` / `Skip` pills; (2) an inline RPE/RIR effort chip strip (`6 · 7 · 8 · 9 · 10 · ½ · ⓘ`); (3) side-by-side glass Weight and Reps `− / +` steppers with `28 px` condensed numerals; and (4) an Undo button, full-width primary red `Log set N` button, and fold chevron.
- **Loaded Barbell Visualizer (`BarbellLoadout`):** Custom proportional diagram showing a brushed steel shaft, collars, sleeves, and IWF color-coded bumper plates (25 kg red, 20 kg blue, 15 kg yellow, 10 kg green, 5 kg white, 2.5 kg red, 1.25 kg steel) with per-side caption.
- **Anatomical Muscle Map & Muscle Tags (`MuscleMap`, `MuscleTag`):** Front-and-back stylized silhouette diagrams shading primary muscles solid and secondary muscles lighter, paired with 8 px plate-colored dot tags (`Chest` red, `Back` blue, `Legs` yellow, `Shoulders` green, `Arms` white, `Core` steel).
- **Competition Plate Glyph (`PlateGlyph`):** Face-on circular bumper plate with embossed inner ring and steel hub, used as empty-state emblems and theme swatches.

## 5. Layout Principles

### Grid & Structure
- **Mobile Portrait First:** Single-column scrolling layout with `16 px` outer screen gutters (`gutter`), `16 px` inner card padding (`cardInset`), and `12–16 px` vertical spacing between sibling cards.
- **2-Column & 3-Column Micro-Grids:** Compact `StatTile` blocks sit side-by-side in 2-up (Home "This week") or 3-up (Trends overview, Workout Summary stats, Pro plan cards) equal-width grids with `8–12 px` gaps; Exercise Library "Browse by muscle" uses a 2-column card grid; Progress Photos uses a 3-column `3:4` portrait grid.

### Whitespace Strategy
- Strict **4 px / 8 px baseline grid** (`4, 8, 12, 16, 24, 32 px`).
- Tight vertical clearance under the status bar so the hero card sits immediately above the fold on compact phones, paired with generous bottom scroll clearance (`navClearance`) so the last item scrolls cleanly past the floating liquid-glass tab bar.

### Alignment & Visual Balance
- Strictly left-aligned editorial headers and card copy for rapid vertical scanning; centered composition reserved for hero celebrations (Workout Summary `100%` score ring, Pro wordmark + illustration, empty states).
- Numeric columns and stat values right-aligned or baseline-aligned with their units (`2,840 kcal`, `16.4k kg lifted`) using tabular numerals.

### Responsive Behavior & Touch
- Every interactive control (tab bar items, steppers, set table checkboxes, RPE chips, rest buttons, icon buttons) enforces a **minimum 48×48 px touch target** (54 px for primary CTAs) for sweaty-hand and mid-workout reliability.
- Layouts gracefully adapt up to 200% system font scale without clipping labels.

## 6. Design System Notes for Stitch Generation

### Language to Use
- Describe surfaces as **"frosted dark charcoal translucent glass cards with a crisp hairline rim and faint top-edge light sheen floating over a matte dark graphite backdrop with an oversized subtle embossed 20 kg competition bumper plate in the top-right corner"**.
- Describe typography as **"tall condensed industrial athletic signage headers and bold tabular display numerals paired with crisp geometric-humanist sans-serif body text"**.
- Describe primary CTAs as **"solid competition bumper-plate crimson red rectangular buttons with softly rounded corners, bold white text, and a subtle darker tactile bottom lip"**.
- Describe navigation as **"a floating pill-shaped liquid-glass bottom navigation capsule with three tabs (Home, Routines, Progress) and a highlighted frosted glass active selection pill"**.

### Color References
- Matte Graphite canvas (`#16171A`)
- Frosted Charcoal Glass cards (`#2B2C2F` / translucent white over graphite)
- Highlighted Glass active surfaces (`#3E3E41`)
- Competition 25 kg CTA Red (`#CC3338`) & Plate Red (`#E0393E`)
- Competition 15 kg Accent Yellow (`#F2C230`)
- Competition 20 kg Blue (`#2F6FD6`) & Sky Blue (`#8AB4F8`)
- Competition 10 kg Green (`#2EA35C`) & Emerald Text (`#5BC98A`)
- Chalk Off-White primary text (`#F2F1EC`) & Muted Chalk secondary text (`#BEBEB9`)

### Component Prompts
- **Up Next Hero Card:** "A generously rounded frosted dark glass hero card showing an oversized condensed routine title 'Push Day', exercise count and duration metadata, colored dot muscle-group tags (Chest, Shoulders, Arms), an exercise preview line, and a full-width competition red primary CTA button with a play icon labeled 'Start workout'."
- **Active Set Logging Deck:** "A docked frosted dark glass bottom panel topped by a thin yellow progress line, featuring a large condensed yellow rest countdown timer with −15, +15, and Skip pills, an inline RPE chip strip (6 to 10), side-by-side glass weight and reps steppers, and a full-width primary red 'Log set 3' button flanked by undo and fold icon buttons."
- **Floating Liquid-Glass Tab Bar:** "A floating pill-shaped frosted dark glass bottom navigation bar with three evenly spaced tabs—Home, Routines, and Progress—featuring a bright translucent pill highlight behind the active tab."

### Incremental Iteration
- Generate all screens in **MOBILE** portrait orientation using the attached **AGAIN Plate Room (Competition Dark)** Stitch Design System—omit raw hex codes and font names from screen generation prompts so the project-level design system governs styling cleanly without token conflict.
- Use targeted `edit_screens` passes for fine adjustments (e.g., adjusting muscle-dot plate colors, perfecting set-table alignment, or refining the embossed plate backdrop).
