# QoL UI: design directions (QOL-VISION)

Backend: `codex-imagegen` (free), via `image-gen.js`. Images are concept mockups downscaled to 960 px wide, 128-color PNG: they fix look and feel only. Behavior and dimensions live in PLAN.md. The game art, flag names, file paths and report rows in the mockups are placeholder, not product features. Mockup text is model-generated; final labels come from the build spec.

Status: the session was unattended, so no user picked. Every pick below is a DEFAULTED pick, awaiting user confirmation.

## Brief

Phase 4/5 adds four surfaces to Droidmac, native macOS look, dark mode:

- FPS HUD: a small overlay over the game window (1 direction).
- Flags pane in the launcher EnvEditor, including the runtime-variant toggle legacy / modern / auto (3 directions).
- ANR "not responding" sheet with Wait / Close (1 direction).
- Crash report view listing hs_err and ANR dumps with Reveal (3 directions).

## FPS HUD

PNG: `docs/design/qol-ui/fps-hud.png`

Rationale: a single corner pill keeps the game viewport unoccluded.

```
┌──────────────────────────────────────────────────────────┐
│● ● ● [icon] Android Game             [dev][vol][kbd] ... │
├──────────────────────────────────────────────────────────┤
│ (compass)  ♥♥♥                      ┌────────────────┐   │
│                                     │FPS 60  ~~~~~~~ │   │
│                                     │         16.6 ms│   │
│                                     └────────────────┘   │
│                                                          │
│ (joystick)                                (run) (sword)  │
└──────────────────────────────────────────────────────────┘
 docs/design/qol-ui/fps-hud.png
```

Visible: a translucent rounded pill in the top-right of the game area with "FPS" and a green "60", a green sparkline, and "16.6 ms" below it right-aligned; a macOS title bar with app name and "Android - Running", plus toolbar icons. Matches the brief fully (FPS, sparkline, frame time).

Chosen: DEFAULTED: the only direction — awaiting user confirmation.

## Flags pane (with runtime-variant toggle)

### Direction A: segmented control above a key/value table

PNG: `docs/design/qol-ui/flags-a-segmented-form.png`

Rationale: variant is a three-segment control on top; the existing env-var table stays as the main content, so it extends the current EnvEditor with the least change.

```
┌──────────────────────────────────────────────────────────┐
│● ● ● [Launcher Settings]                                 │
│ General    │ Environment Flags                           │
│ Library    │ ┌─────────────────────────────────────────┐ │
│ Runtimes   │ │Runtime variant [Auto|Modern|Legacy]     │ │
│[Env Flags] │ │ Legacy uses the compatibility runtime...│ │
│ Downloads  │ └─────────────────────────────────────────┘ │
│ Updates    │ ┌ Environment Flags ──────────────────────┐ │
│ Advanced   │ │[x]Enabled  Key            Value         │ │
│            │ │[x] VK_ICD_FILENAMES  /usr/local/...json │ │
│            │ │[x] MTL_HUD_ENABLED   1                  │ │
│            │ │[ ] DXVK_LOG_LEVEL    warn               │ │
│            │ └─────────────────────────────────────────┘ │
│            │ [+][-]                                      │
└──────────────────────────────────────────────────────────┘
 docs/design/qol-ui/flags-a-segmented-form.png
```

Visible: sidebar with General, Library, Runtimes, Environment Flags (selected), Downloads, Updates, Advanced; segmented control Auto (selected, blue), Modern, Legacy with a one-line caption; a table with Enabled checkbox, Key, Value columns and five rows; "+" and "-" buttons. Not shown: a restart-required note, or any per-flag description.

### Direction B: sidebar page with variant pop-up and toggle list

PNG: `docs/design/qol-ui/flags-b-sidebar-popup.png`

Rationale: friendlier for non-technical users (described toggles), but it replaces raw key/value editing with a fixed flag list.

```
┌──────────────────────────────────────────────────────────┐
│● ● ●                                                     │
│ [Launcher] │ Flags                                       │
│ General    │ Configure runtime variants and flags...     │
│ Environment│ ┌─────────────────────────────────────────┐ │
│[Flags]     │ │Runtime variant         [Modern ▾][Modern]│ │
│            │ │   ┌ Auto ┐                              │ │
│            │ └───│✓Modern│──────────────────────────────┘ │
│            │ Runtime flags                               │
│            │  GPU Acceleration  desc ............ (on)   │
│            │  Sandboxed Runtime desc ............ (off)  │
│            │  Fast Startup      desc ............ (on)   │
│            │  Verbose Logging   desc ............ (off)  │
│            │  Experimental Feat desc ............ (off)  │
└──────────────────────────────────────────────────────────┘
 docs/design/qol-ui/flags-b-sidebar-popup.png
```

Visible: sidebar with General, Environment, Flags (selected); a "Runtime variant" row with a pop-up menu open showing Auto, Modern (checked), Legacy and a green "Modern" badge of the active variant; a "Runtime flags" list of five toggles, each with a description. Not shown: raw key/value editing or a restart note.

### Direction C: key/value table plus Runtime inspector card

PNG: `docs/design/qol-ui/flags-c-inspector-card.png`

Rationale: keeps the raw env table and adds a side card with a three-way radio group, each option described, and an explicit restart note.

```
┌──────────────────────────────────────────────────────────┐
│● ● ● Launcher                                            │
│ General    │ [flask] Environment Editor                  │
│ Library    │ ┌ Key ───── Value ──────┐ ┌ Runtime ───────┐ │
│ Updates    │ │APP_ENV    [development]│ │( ) Legacy      │ │
│[Environmts]│ │LOG_LEVEL   debug       │ │    orig. runtime│ │
│ Extensions │ │API_BASE_URL https://.. │ │( ) Modern      │ │
│ About      │ │FEATURE_FLAGS ...       │ │    newer runtime│ │
│            │ │CACHE_DIR   ~/Library.. │ │(o) Auto        │ │
│            │ │RUNTIME_OPTS ...        │ │ ┌ Restart req. ┐│ │
│            │ │[+][-]                  │ │ └──────────────┘│ │
│            │ └────────────────────────┘ └────────────────┘ │
│            │                          [Revert] [Apply]    │
└──────────────────────────────────────────────────────────┘
 docs/design/qol-ui/flags-c-inspector-card.png
```

Visible: sidebar General, Library, Updates, Environments (selected), Extensions, About; a two-column Key/Value table with seven rows, the first value in an edit field; a "Runtime" card with radio options Legacy, Modern, Auto (selected, marked recommended), each with a one-line description; a blue "Restart required" info box; Revert and Apply (primary) buttons. Not shown: per-flag toggles.

### Chosen direction

DEFAULTED: Direction C (over A and B; it is the only one that shows all three variants with a plain-language description, states that a restart is needed, and gives Revert/Apply, while keeping the raw key/value env editor the EnvEditor already is; B would replace raw editing with a fixed list) — awaiting user confirmation.

Chosen PNG: `docs/design/qol-ui/flags-c-inspector-card.png`

Carry-overs (design notes, not yet user-approved):
- A's per-row Enabled checkbox is worth adding to C's table.
- Variant ordering in the final UI should follow the build spec (legacy / modern / auto); the mockup lists Legacy, Modern, Auto.

## ANR sheet

PNG: `docs/design/qol-ui/anr-sheet.png`

Rationale: a native sheet over the dimmed game window blocks the frozen game without a separate window.

```
┌──────────────────────────────────────────────────────────┐
│● ● ●          [pad] Galaxy Frontier                      │
├──────────────────────────────────────────────────────────┤
│      ┌───────────────────────────────────────┐           │
│      │ [icon]  App Not Responding            │           │
│      │         Game is not responding.       │           │
│      │         The app appears to be unrespo-│           │
│      │         nsive. Wait or close it now.  │           │
│      │                     [Wait]  [Close]   │           │
│      └───────────────────────────────────────┘           │
│  (dimmed game menu: Continue, New Game, Settings, Quit)  │
└──────────────────────────────────────────────────────────┘
 docs/design/qol-ui/anr-sheet.png
```

Visible: a dark sheet attached under the title bar with app icon, bold title "App Not Responding", bold line "Game is not responding.", a two-line explanation, a grey "Wait" and a red "Close" button; the game window dimmed behind it. Matches the brief (Wait/Close, destructive Close). The mockup shows no dump-saved note.

Chosen: DEFAULTED: the only direction — awaiting user confirmation.

## Crash report view

### Direction A: table with type badges

PNG: `docs/design/qol-ui/crash-a-table.png`

Rationale: simplest list: one row per report, a single toolbar Reveal action, and a type filter.

```
┌──────────────────────────────────────────────────────────┐
│● ● ● [!] Crash Reports      [Reveal in Finder] [r] [...] │
├──────────────────────────────────────────────────────────┤
│ Type     App                 Date v            Size      │
│ [hs_err] IntelliJ IDEA       Jan 26, 10:24 PM  14.9 MB   │
│[ANR    ] Spotify (selected)  Jan 26, 8:17 PM   512 KB    │
│ [hs_err] Minecraft           Jan 25, 9:03 PM   18.4 MB   │
│ [ANR]    Slack               Jan 25, 4:11 PM   628 KB    │
├──────────────────────────────────────────────────────────┤
│ 8 reports                           [All|Crash|ANR]      │
└──────────────────────────────────────────────────────────┘
 docs/design/qol-ui/crash-a-table.png
```

Visible: purple "hs_err" and orange "ANR" badges; app icon and name, Date (sorted, chevron), Size columns; one selected row; "Reveal in Finder" in the title bar plus refresh and more buttons; "8 reports" count and an All/Crash/ANR filter at the bottom. Not shown: a report preview.

### Direction B: master-detail with stack trace

PNG: `docs/design/qol-ui/crash-b-master-detail.png`

Rationale: read the report in place; heavier, and reports can be megabytes.

```
┌──────────────────────────────────────────────────────────┐
│● ● ● [!] Crash Reports                                   │
│ All (12)  │ All Reports  [search]│ hs_err_pid8420.log    │
│ Favorites │ v Minecraft 5 reports│ Minecraft - hs_err    │
│ Deleted   │  hs_err_pid8420 [hs] │ [Reveal in Finder][Copy]
│ Apps      │  ANR_2025-..txt [ANR]│ ┌───────────────────┐ │
│ Minecraft │  ...                 │ │# A fatal error has│ │
│ Android Em│ v Android Emulator   │ │# SIGSEGV (0xb) at │ │
│ IntelliJ  │  ...                 │ │Stack: [0x0000...] │ │
│           │ > IntelliJ IDEA      │ │J net.minecraft... │ │
└──────────────────────────────────────────────────────────┘
 docs/design/qol-ui/crash-b-master-detail.png
```

Visible: sidebar All Reports (12), Favorites, Deleted and per-app filters; a middle list grouped by app with file-type icons and hs_err/ANR chips; a detail pane with file name, app, timestamp, "Reveal in Finder" and "Copy", and a monospaced hs_err excerpt. Adds Favorites and Deleted, which are not in the brief.

### Direction C: card grid

PNG: `docs/design/qol-ui/crash-c-card-grid.png`

Rationale: scannable one-line summaries, but a grid wastes space once there are many reports.

```
┌──────────────────────────────────────────────────────────┐
│● ● ●                                                     │
│ [Launcher] │ Launcher Crash Reports        [search...]   │
│ Home       │ 9 reports                                   │
│[Crash Rpts]│ ┌ Minecraft [hs_err]┐┌ Minecraft [ANR dump]┐ │
│ Logs       │ │ JVM crash: SIGSEGV││ main thread blocked ││
│ Settings   │ │          [Reveal] ││          [Reveal]   ││
│            │ └───────────────────┘└─────────────────────┘ │
│            │ ...three columns, three rows of cards...     │
└──────────────────────────────────────────────────────────┘
 docs/design/qol-ui/crash-c-card-grid.png
```

Visible: sidebar Home, Crash Reports (selected), Logs, Settings; a search field; a 3x3 grid of cards each with app icon, name, purple "hs_err" or orange "ANR dump" chip, relative time, a one-line summary and a "Reveal" button. Shows no sizes and no sort or filter by type.

### Chosen direction

DEFAULTED: Direction A (over B and C; it covers exactly the brief (type, app, date, reveal) with the least UI to build, shows size, which matters for multi-MB hs_err files, and sorts and filters by type; B's in-place viewer and C's summaries can come later) — awaiting user confirmation.

Chosen PNG: `docs/design/qol-ui/crash-a-table.png`

Carry-overs (design notes, not yet user-approved):
- Use C's "ANR dump" chip wording and a one-line summary column if cheap to extract.
- Selecting a row with Reveal in Finder is the only required action; B's inspector is optional follow-up.

## Summary of picks

| Surface | Chosen | PNG | Status |
|---|---|---|---|
| FPS HUD | only direction | `docs/design/qol-ui/fps-hud.png` | DEFAULTED, awaiting user confirmation |
| Flags pane + variant toggle | C | `docs/design/qol-ui/flags-c-inspector-card.png` | DEFAULTED, awaiting user confirmation |
| ANR sheet | only direction | `docs/design/qol-ui/anr-sheet.png` | DEFAULTED, awaiting user confirmation |
| Crash report view | A | `docs/design/qol-ui/crash-a-table.png` | DEFAULTED, awaiting user confirmation |
