// Overlay window + F1 hint layer (P3-OVERLAY-WINDOW, AC-27).
//
// A borderless transparent child window sits above the app window. It ignores
// the mouse unless edit mode is on, so it never steals a game touch. The F1 hint
// layer draws the active profile's bindings as key-cap chips. The palette and
// popover editing UI (P3-OVERLAY-PALETTE) plug into OverlayContentView().
//
// Every entry point is main-thread safe: off-main calls hop to the main queue.
#pragma once

#include <cstddef>
#include <string>

namespace macapk::overlay {

// Fills `out` with the active profile name. Returns false when none is known.
using ProfileNameProvider = bool (*)(char* out, size_t cap);

// Registers where the hint layer learns the active profile's name.
void SetProfileNameProvider(ProfileNameProvider provider);

// Attaches the overlay as a child window of `nsWindow` (an NSWindow*, passed
// as a plain pointer so MRC callers need no ARC bridging). Idempotent per
// parent; re-attaches when the parent changes.
void Attach(void* nsWindow);

// F1 hint layer. Toggle() attaches lazily to `fallbackParent` when needed.
bool HintsVisible();
void SetHintsVisible(bool visible);
void ToggleHints(void* fallbackParent);

// Hint opacity in [0.1, 1.0], stored under NSUserDefaults "DroidmacHintOpacity".
double HintOpacity();
void SetHintOpacity(double opacity);

// Edit mode flips ignoresMouseEvents. Off by default.
bool EditMode();
void SetEditMode(bool on);

// Receives the editor's serialized v2 profile JSON (UTF-8) and persists it, which
// reloads the active profile (KeyBindProfiles.saveFromEditor over JNI). Returns
// false when the save was rejected.
using ProfileSaver = bool (*)(const char* json);
void SetProfileSaver(ProfileSaver saver);

// Macro record / play over JNI (com.macapk.loader.MacroPlayer.ui*). `arg` is the
// control JSON for Play; `out` receives the events JSON array from StopRecording.
// StartRecording returns false when the input recorder is off or a macro is busy.
enum class MacroOp { StartRecording, StopRecording, Play, Stop };
using MacroBridge = bool (*)(MacroOp op, const char* arg, std::string* out);
void SetMacroBridge(MacroBridge bridge);

// Shift+F1: toggles edit mode (palette + control handles), attaching lazily.
void ToggleEdit(void* fallbackParent);
bool IsEditKey(void* nsEvent);

// The NSView* the palette adds its subviews to, or nullptr before Attach().
void* OverlayContentView();

// Re-reads the active profile and redraws the hint chips.
void ReloadHints();

// Reports whether `nsEvent` (an NSEvent*) is the F1 hint key with no modifiers.
bool IsHintKey(void* nsEvent);

// DROIDMAC_OVERLAY_DEBUG=1: logs the window list with z-order.
void DebugSnapshot(const char* why);

}  // namespace macapk::overlay
