# Legacy variant 2f regression checklist (P2-REGRESSION, AC-20)

Host: macOS 15.8 (Darwin 24.6), Apple Silicon, screen LOCKED for the whole run
(`CGSSessionScreenIsLocked = true`; System Events reports no menu bar for the
app). Variant: legacy (`runtime-variant` = legacy in the isolated HOME), sdk 12.0
stamp. Attempt 2, after e3c91c6 (tripwire installs guest TLS on never-installed
threads).

Isolated setup (nothing installed or user-owned was touched): copy of
`build/dist/Droidmac.app` in a temp tree, its `libmacapk-bionic-shim.dylib`
replaced with the rebuilt one (sha1 `5937f32e...`, confirmed identical in the
staged runtime), ad-hoc re-signed copy only; temp `HOME`/`CFFIXED_USER_HOME`,
`MACAPK_KEEP_BACKGROUND=1`; Master Duel 2.9.0 xapk installed via the copy's
`macapk-installhelper`. The app's stdout/stderr was the log. Cleanup: SIGTERM to
processes under the temp tree, `lsregister -u`, temp tree removed.

Evidence: `docs/legacy-regression-2f/masterduel-legacy-run.txt` (filtered log,
first 80 lines without ANR/class-load noise) and
`docs/legacy-regression-2f/masterduel-legacy-language-screen.png`
(`screencapture -l <window id>` of the running window, no new TCC grant asked).

## Verdict

The tripwire blocker is gone: `[x18] variant=legacy have_api=0 survives=1
pid=83030`, no `TRIPWIRE` line, `UnityMain` looper started, `ViewCanvasDriver:
surfaceChanged 5120x2774`, and Master Duel reached and rendered its first
in-app screen ("Language / Selected Language: English / OK") after ~4 minutes
including first-run dex conversion. `no renderer resolved yet (rndrr=null)`
did not appear in this run (0 hits), so there is nothing to compare against
modern. No sdk-12 linked-on-or-after difference was observed, so no source
change was made.

## Checklist

| # | Item | Status | Evidence |
|---|------|--------|----------|
| 1 | Window resize and fullscreen | NEEDS YOU | Window exists, 2560x1415pt, on screen (CGWindowList). Master Duel is class C3 size-compat, `resizeable=0`, so resize cannot be exercised with this app anyway; the screen was locked so System Events had no menu bar to drive. Steps: with an unlocked screen, run an app with a resizable window policy, drag the window edge, press the green button for fullscreen, confirm the Metal layer refills and input hits line up. |
| 2 | IME text input | NEEDS YOU | Steps: switch input source to Japanese Hiragana, click an in-app text field, type `nihongo`, confirm composition and commit; hold `e` for the accent popup. |
| 3 | Web-view app | NEEDS YOU: no test apk available | Only the Master Duel xapk exists in ~/Downloads and it never opened a web view on the path reached. `webview: WKWebView bridge registered` loads. Needs an apk that opens a WebView (any app with a login or help page). |
| 4 | Camera permission prompt | NEEDS YOU | `CameraBridge: registered 30 methods` loads. Steps: run an app that opens the camera, click Allow, confirm preview and that the prompt names the app. TCC untouched. |
| 5 | Microphone permission prompt | NEEDS YOU | `AudioInputBridge: registered 10 methods` loads. Steps: run an app that records, click Allow, confirm level or recording. TCC untouched. |
| 6 | Gamepad | NEEDS YOU | No controller attached. Steps: pair a controller, launch an app, confirm button and stick events and a `gamepad:` connect line. |
| 7 | Audio output | pass (path open, audible level not measured) | `NativeAudio: registered 43 methods`; FMOD (`org.fmod.FmodAndroidAudioManager`) loaded; `sample` of pid 83030 shows a live `com.apple.audio.IOThread.client` in `HALC_ProxyIOContext::IOWorkLoop`, i.e. an open CoreAudio output stream. Not confirmed audible (locked screen, no capture). |
| 8 | Video playback | NEEDS YOU: no test apk available | `NativeMedia: registered 17 methods` and VideoToolbox methods load. Needs an apk that plays a video (Master Duel plays none before login). |
| 9 | Rotate (orientation change) | NEEDS YOU | Cmd+R is the View > Rotate item (`cocoa_bridge.mm` around 10325); the locked screen has no menu bar to drive it. Steps: unlocked, press Cmd+R, confirm the window transposes and the log shows the resize and orientation line. |
| 10 | First frame renders on legacy (added) | pass | `masterduel-legacy-language-screen.png`; log `Mac.apk.ViewCanvasDriver: surfaceChanged 5120x2774` and `Mac.apk.SurfaceView: overlay driver registered 5120x2774`. |

Rows 1, 2, 4, 5, 6, 9 need a person and an unlocked screen; rows 3 and 8 also
need a different apk. Row 7 is a pass on path evidence only.

## Static audit for sdk-12 linked-on-or-after differences (no run evidence)

Candidates only, none observed: `NSView.clipsToBounds` defaults to YES when
linked below sdk 14 (modern default NO) and no `.mm` file sets it; `[NSApp
activate]` (cocoa_bridge.mm:11713) and `activateIgnoringOtherApps:` sites
(cocoa_bridge.mm:4265, 10792, 11233, applink_window.mm:221, gms_signin.mm:126)
behave per link version for cooperative activation. If rows 1 or 9 show clipped
overlay or a window that fails to come forward on legacy, set
`clipsToBounds = NO` on the content and overlay views, and use
`activateIgnoringOtherApps:` on legacy, explicitly.

## AC-17 side check (broker, STAMP verdict)

NOT CLOSED, unchanged. `docs/broker-x18.md` verdict is STAMP. Only one `[x18]
variant=` line appeared in the whole run (app pid 83030). No service-host
(broker) pid started: Master Duel's GMS calls resolved in-process
(`ServiceRegistry: implicit ... MeasurementBrokerService`, GmsClient
"unable to connect"). Closing it needs an app that makes `SystemServer.launch`
start the broker, or `--gms signin-window` (auth, not run), then
`grep '\[x18\] variant=' ` showing a line per service-host pid.

## Source change

None. `runtime/src/cocoa_bridge.mm` is not changed by this row (the diff in the
working tree there belongs to P3-MODIFIERS and others).
