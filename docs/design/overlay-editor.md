# Overlay editor + F1 hint layer: design directions (P3-VISION, AC-27)

Backend: `codex-imagegen` (free), via `image-gen.js`. Images are 1672x941 concept mockups: they fix look and feel only. Behavior and dimensions live in PLAN.md (P3-OVERLAY-WINDOW, OVERLAY-PALETTE, CONTROLS-*, MACRO-UI, GAMEPAD-TOUCH). The game art in the mockups is placeholder, not a product feature.

## Brief

Droidmac runs Android games in native macOS windows. Phase 3 adds a keymapping overlay editor drawn over the game window:

- a palette of control types: Tap, WASD (joystick), Aim (mouse-look), Swipe, Macro, Shake;
- draggable and resizable control handles on top of the game;
- a per-control settings panel: key, size, opacity, sensitivity, turbo;
- an F1 hint layer showing key labels over the game during play.

Goals: least occlusion of the game, a discoverable palette, a clear selected-control state. Original design, native macOS look.

## Direction A: floating palette + anchored popover

PNG: `docs/design/overlay-editor/direction-a-floating-palette.png`

Rationale: chrome is limited to a slim left palette and a popover next to the selected control, so the game viewport stays full-size.

```
┌──────────────────────────────────────────────────────────┐
│● ● ● Action Mobile              [Keymap] [Done] [...]    │
├────┬─────────────────────────────────────────────────────┤
│Tap │      (Swipe)                       ┌ ─ ─ ─ ─ ─ ┐    │
│WASD│                    (M)             │    Aim    │    │
│Aim │                                    └ ─ ─ ─ ─ ─ ┘    │
│Swip│              ┌Tap──────────┐           (Q)  (E)     │
│Macr│   (W)        │Key  [F]    ▾│                         │
│Shak│ (A)( )(D)    │Size  ──●100%│        ((F))            │
│    │   (S)        │Opacity─●80% │      (Shift)  (Space)   │
│    │              │Sensit. ●1.00│                         │
│    │              │Turbo   [ ]  │                         │
└────┴──────────────┴─────────────┴─────────────────────────┘
 docs/design/overlay-editor/direction-a-floating-palette.png
```

Visible: palette tiles Tap/WASD/Aim/Swipe/Macro/Shake; selected Tap control "F" with a bright ring and four handle dots; popover with Key, Size, Opacity, Sensitivity, Turbo and a delete icon; Keymap and Done in the title bar. Not shown: an explicit F1 hint toggle.

## Direction B: top toolbar + right inspector sidebar

PNG: `docs/design/overlay-editor/direction-b-inspector-sidebar.png`

Rationale: conventional macOS inspector layout. Settings are always visible and numeric (X/Y/W/H), but the sidebar takes about 20% of the width.

```
┌──────────────────────────────────────────────────────────┐
│● ● ● Keymap Editor [Tap][WASD][Aim][Swipe][Macro][Shake] │
│                                          [Preset▾][Done] │
├──────────────────────────────────────────┬───────────────┤
│ [Shake]                 ┌─ Aim ─────┐    │ Tap       [del]│
│                         │           │    │ Key   [Space x]│
│          ┌─Swipe──┐     └───────────┘    │ Tap Type [Tap▾]│
│  ┌─────┐                          (Tap)  │ Repeat   [ ]   │
│  │W    │                  (Tap)           │ Display        │
│  │A ( )D│                                │ Label [Tap]    │
│  │ S   │       [Macro]            ((Tap))│ Size  120 pt   │
│  └─────┘                  (Run)          │ Opacity ──●100%│
│                                          │ Position & Size│
│                                          │ X 1432  Y 804  │
│                                          │ W 160   H 160  │
└──────────────────────────────────────────┴───────────────┘
 docs/design/overlay-editor/direction-b-inspector-sidebar.png
```

Visible: tool palette as icon tabs in the title bar; every control has square resize handles; selected control has a glow ring; inspector fields Key, Tap Type, Repeat, Label, Size, Opacity, X/Y/W/H. Not shown: Sensitivity or Turbo; no F1 hint layer.

## Direction C: bottom dock + settings strip, play/edit modes

PNG: `docs/design/overlay-editor/direction-c-bottom-dock.png`

Rationale: pairs a Play/Edit toggle and key-cap chips (the F1 hint look) with a slide-up palette dock. It costs about 28% of the height while editing.

```
┌──────────────────────────────────────────────────────────┐
│● ● ● Mobile Action Game  Keymapping Editor [Play][Edit]  │
│                                     [F1 Hint] [?] [gear] │
├──────────────────────────────────────────────────────────┤
│                              ┌ ─ ─ ─ ─ ─ ─ ┐             │
│     (W)                      │   (mouse)   │             │
│  (A)( )(D)                   └ ─ ─ ─ ─ ─ ─ ┘             │
│     (S)                              (Q)   (E)           │
│                                    [Space]  ((sword))    │
├──────────────────────────────────────────────────────────┤
│ Aim | Mode [Mouse Look▾] Sens ──●1.00 [ ]Invert Y [x]Lock│
├──────────────────────────────────────────────────────────┤
│ [Add Control] [Tap] [WASD] [[Aim]] [Swipe] [Macro] [Shake]│
└──────────────────────────────────────────────────────────┘
 docs/design/overlay-editor/direction-c-bottom-dock.png
```

Visible: key-cap chips W A S D, Q, E, Space on controls; selected Aim zone with a dashed purple frame and corner brackets; "F1 Hint" button in the title bar; a settings strip (Mode, Sensitivity, Invert Y, Lock to Game View, duplicate, delete); a bottom palette dock with Add Control. Not shown: size or opacity fields.

## Chosen direction

DEFAULTED: Direction A (over B and C; least occlusion because the game keeps its full viewport and only a narrow palette plus one popover are drawn, the palette is always labeled and discoverable, and the selected control has an unambiguous ring plus handles with its settings anchored beside it, covering every field the brief lists: key, size, opacity, sensitivity, turbo) — pending user confirmation.

Chosen PNG: `docs/design/overlay-editor/direction-a-floating-palette.png`

Carry-overs (design notes, not yet user-approved):
- F1 hint layer: A has no explicit hint view. Borrow C's key-cap chips over each control (also visible on A's handles) and a dimmed scrim, toggled by F1.
- B's numeric X/Y/W/H fields could become an optional "Advanced" section in A's popover.
- Mockup text is model-generated; final labels come from the build spec.
