# Input manual checklist (P3-MANUAL-CHECK)

Covers AC-22, AC-24, AC-28. These are the paths the inject verbs
(`MACAPK_INJECT_FILE`, `MACAPK_DEBUG_HOSTKEY_FILE`) cannot reach, because they
enter below the ObjC layer: `flagsChanged:` deltas, the OS key-repeat flag,
focus-loss release, and real cursor capture. The optional debug-only native
inject hook is not built (CONTEXT marks it optional), so these need a person at
the keyboard and mouse.

## Status legend

- PASS: ran, with the game name and an observation filled in.
- NEEDS YOU: hands-on, not performed. An agent cannot press keys or move a real
  mouse. The Game and Observation cells stay empty until a person runs the row.
- No row below is recorded PASS. Nothing here is a pass until a person fills it in.

Fill in the Game and Observation cells, then change NEEDS YOU to PASS (or FAIL
with the symptom). Test games: one mouse-look game (it calls
`View.requestPointerCapture`, e.g. an FPS) and one touch-only game (no capture
request; use it with Aim or Mouse as Finger). Use a dev build or the staged app
you normally run; do not rebuild or re-sign anything for this checklist.

Key facts from the code: F2 (kVK_F2, 120) is the capture toggle and is never
seen by the guest. Shift+F1 and F1 are the overlay keys (`overlay_editor.mm`).
Menu tags: "Aim (Mouse Look)" 0x741B, "Mouse as Finger" 0x741A.

## Agent-run results (this session)

| Check | Command | Result |
|---|---|---|
| Replay checker selftest | `bash scripts/input_replay_check.sh selftest` | selftest: PASS (bad fixtures rejected as expected) |
| Capture contract (native) | `bash runtime/test/capture_contract/run.sh` | capture_contract OK (20 checks) |
| Capture signal safety | `bash runtime/test/capture_signal/run.sh` | resign-close and close-exit: one release, no crash; handler body is only the flag store and write(2) |
| Live replay | `bash scripts/input_replay_check.sh live` | exit 3, NEEDS YOU (see R-1) |

The capture and signal harnesses need
`DYLD_FALLBACK_LIBRARY_PATH=$PWD/thirdparty/angle-prebuilt/lib`.

## Hands-on rows

### A. Modifiers and key repeat (AC-22)

| ID | Steps | Expected | Status | Game | Observation |
|---|---|---|---|---|---|
| M-1 | Bind Shift to an action (e.g. sprint). Press and hold Shift alone, release. | DOWN on press, UP on release; no key stays stuck. | NEEDS YOU | | |
| M-2 | Same with Control and with Option (Alt). | Each gives its own DOWN/UP (Ctrl=113, Alt=57, Shift=59). | NEEDS YOU | | |
| M-3 | Hold Shift, then also hold Control, release Shift first, then Control. | Per-key deltas: Shift UP while Control stays down; no extra DOWN. | NEEDS YOU | | |
| M-4 | Hold Shift, then Cmd+Tab away. Return and check the game. | Shift is released on resign; not stuck after return. | NEEDS YOU | | |
| K-1 | Hold a bound letter key for 3 s (past the OS repeat delay). | One DOWN, then continuous hold; no repeated DOWN storm, no release gap. | NEEDS YOU | | |
| K-2 | In a text field, hold a letter key. | Characters repeat as the OS repeats them (repeat is not swallowed for text). | NEEDS YOU | | |
| K-3 | Hold a bound key, click the title bar of another app, release the key while away, return. | Key is not stuck down (release on resign-key). | NEEDS YOU | | |

### B. Release on resign-key and overlay (AC-24)

| ID | Steps | Expected | Status | Game | Observation |
|---|---|---|---|---|---|
| R-r1 | Hold a joystick key and a fire key, Cmd+Tab away. | All virtual pointers lifted (UP / POINTER_UP); on return nothing is held. | NEEDS YOU | | |
| O-1 | Press F1. | Overlay hint layer toggles; the key is swallowed (the game does not see F1). | NEEDS YOU | | |
| O-2 | With hints on, check z-order against the game window and other apps' windows. | Hints sit over the game only, never over other apps; the game stays interactive. | NEEDS YOU | | |
| O-3 | Switch the active profile (profile menu). | Hints refresh within about 0.4 s; no stale hints from the old profile (OVERLAY-PALETTE fix). | NEEDS YOU | | |

### C. Cursor capture and release (AC-28)

Run each row once in the mouse-look game and once in the touch-only game (with
Aim on). Observation should note whether the cursor was hidden/frozen before
and visible/free after.

| ID | Steps | Expected | Status | Game | Observation |
|---|---|---|---|---|---|
| C-1 | Mouse-look game: get into gameplay so it requests capture. | Cursor hidden and frozen; mouse moves look around. | NEEDS YOU | | |
| C-2 | While captured, press F2 (toggle key). | Cursor freed and visible; game does not receive F2; look stops. | NEEDS YOU | | |
| C-3 | Press F2 again or click back in (per game). | Capture re-engages only if the app asks; no stuck hidden cursor. | NEEDS YOU | | |
| C-4 | While captured, Cmd+Tab to another app. | Resign-key frees the cursor immediately; cursor visible in the other app. | NEEDS YOU | | |
| C-5 | While captured, close the window (red button). | Cursor free and visible after close; no frozen pointer. | NEEDS YOU | | |
| C-6 | While captured, quit with Cmd+Q. | Cursor free after exit; system pointer moves normally. | NEEDS YOU | | |
| C-7 | While captured, from a terminal run `kill -TERM <pid>` (and separately `kill -INT <pid>`). | Cursor free after the process dies; the signal path releases without waiting on the JVM. | NEEDS YOU | | |
| C-8 | Touch-only game: menu "Aim (Mouse Look)" on, click into the window. | Cursor captured; mouse movement aims one pointer; left click fires. | NEEDS YOU | | |
| C-9 | Touch-only game, Aim on: repeat C-2, C-4, C-5, C-6, C-7. | Same release behavior as the mouse-look game; Aim shows off after release (macapkAimDisengage). | NEEDS YOU | | |
| C-10 | Touch-only game: menu "Mouse as Finger" on, drag on the screen. | Mouse acts as a touchscreen finger on the next press; resets after restart. | NEEDS YOU | | |
| C-11 | Mouse-look game: turn Aim on while the app already holds capture. | Beep, app capture kept (an app View wins over host aim). | NEEDS YOU | | |

### D. Overlay palette (OVERLAY-PALETTE, c4a00c9)

Compare against the Direction A mockup.

| ID | Steps | Expected | Status | Game | Observation |
|---|---|---|---|---|---|
| P-1 | Press Shift+F1. | The Direction A palette opens. | NEEDS YOU | | |
| P-2 | Drag a tile; corner-resize another. | Tile moves and resizes smoothly, stays in the window. | NEEDS YOU | | |
| P-3 | Open a tile's popover; assign key, size, opacity, sensitivity, turbo, gamepad button; then delete a tile. | Each field sticks; delete removes the tile. | NEEDS YOU | | |
| P-4 | Save. | The active profile reloads without restarting the app; edits are live. | NEEDS YOU | | |
| P-5 | Switch profile after saving. | Hints refresh within about 0.4 s. | NEEDS YOU | | |

Known gap (not a failure): opacity and sensitivity are saved to the profile but
are not yet read by Java, so changing them has no visible effect in game yet.

### E. Menu items and macro UI

| ID | Steps | Expected | Status | Game | Observation |
|---|---|---|---|---|---|
| U-1 | Open the controls menu. | "Aim (Mouse Look)" (tag 0x741B) and "Mouse as Finger" (tag 0x741A) are present with the tooltips from the code; check marks match state. | NEEDS YOU | | |
| U-2 | Toggle each item on, off, on. | Check mark follows; Aim off also releases capture. | NEEDS YOU | | |
| MU-1 | Macro UI (P3-MACRO-UI, landed). In the overlay editor: (a) press Record, perform a tap, a drag and a key press, then press Shift+F1 to finish; (b) set Loops to 3 and Speed to 2x, press Play; (c) set Loops to 0 (until stopped), press Play, then press Stop. | (a) Recording ends on Shift+F1 and the macro holds your gestures; replay never ends with Shift held. (b) Plays 3 times at double speed and ends with nothing held. (c) Repeats until Stop. | NEEDS YOU | | |
| MU-2 | Stop mid-gesture: play a macro containing a long drag and a held key, press Stop while the finger is down and the key is held. Also try Play while a recording is active. | Every finger and key is lifted at once (nothing stays pressed in the app); Play is refused while recording. | NEEDS YOU | | |
| MU-3 | Bound-key edge: bind a key to a macro and hold it down; then hold it again, press Cmd+Tab while holding, return to the app, and press the key once. | Holding the key does not restart the macro (no auto-repeat re-trigger); after the focus loss the single press fires the macro without needing a prior release. | NEEDS YOU | | |

### F. Live replay (REPLAY-ASSERT)

| ID | Steps | Expected | Status | Game | Observation |
|---|---|---|---|---|---|
| R-1 | See command below. | Exit 0, trace passes the checker (no double delivery, nothing left held). | NEEDS YOU | | |

There is no launchable dev Droidmac app for the agent, so the live run is NEEDS
YOU. `scripts/input_replay_check.sh live` exits 3 without
`DROIDMAC_REPLAY_LAUNCH`. Run it with a command that starts the app windowed on
a profile binding joystick=51 and fire=62 with aim capture freed by 111. The
launched command must honour `MACAPK_INJECT_FILE` and print
`DROIDMAC_TRACE_TOUCH` lines to stderr:

```
DROIDMAC_REPLAY_LAUNCH='<your dev launch command for the APK>' \
  bash scripts/input_replay_check.sh live
```

Optional env: `DROIDMAC_REPLAY_JOY_KEY`, `_FIRE_KEY`, `_AIM_FREE_KEY`,
`_PAD=1`, `_MACRO_KEY` / `_MACRO_LOOPS` / `_MACRO_GESTURES_PER_LOOP`,
`_SECONDS` (header of the script lists them).
