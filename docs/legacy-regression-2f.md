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

Evidence: `docs/legacy-regression-2f/masterduel-legacy-run.txt` (filtered log: the first 80
lines without ANR/class-load noise, then lines 82-89 appended from the surviving
full log with private paths scrubbed) and
`docs/legacy-regression-2f/masterduel-legacy-language-screen.png`
(`screencapture -l <window id>` of the running window, no new TCC grant asked).

## Verdict

Grounded only in the committed transcript (line numbers are lines of
`masterduel-legacy-run.txt`) and the PNG:

- Line 58: `[x18] variant=legacy have_api=0 survives=1 pid=83030`. The first 80
  lines contain no `TRIPWIRE`. Lines 82-89 are excerpts appended from the
  surviving full log (`/tmp/p2reg-full.log`, 10677 lines, prefixed with their
  full-log line numbers); that full log also has 0 `TRIPWIRE` hits.
- The run continued past the x18 line to a rendered in-app screen
  ("Language / Selected Language: English / OK", the PNG, ~4 minutes including
  first-run dex conversion). A TRIPWIRE abort would have prevented that.
- Line 83: `loop() START (unified) on thread=UnityMain`. Line 84: `loadClass(org.fmod.FmodAndroidAudioManager`.
  Lines 85-86: `ViewCanvasDriver: surfaceChanged 5120x2774` and `SurfaceView: overlay driver registered 5120x2774`.
- Lines 87-89: `macapkDrawFrame skip #N: no renderer resolved yet (rndrr=null m=null)`
  appears in the full log 8 times (up to `skip #3000`, last at full-log line
  10664). An earlier draft of this doc said 0 hits; that was wrong. Whether
  this also happens on modern was not compared, and why it persists while the
  PNG shows a rendered screen is unexplained. Open.

No sdk-12 linked-on-or-after difference was observed, so no source change was
made.

Summary: pass = row 10 only (first frame, PNG). Rows 1-9 are NEEDS YOU, with
steps below. AC-20 stays open; the AC-17 broker check stays open.

## Checklist

| # | Item | Status | Evidence |
|---|------|--------|----------|
| 1 | Window resize and fullscreen | NEEDS YOU | Window exists, 2560x1415pt, on screen (CGWindowList). Master Duel is class C3 size-compat, `resizeable=0`, so resize cannot be exercised with this app anyway; the screen was locked so System Events had no menu bar to drive. Steps: with an unlocked screen, run an app with a resizable window policy, drag the window edge, press the green button for fullscreen, confirm the Metal layer refills and input hits line up. |
| 2 | IME text input | NEEDS YOU | Steps: switch input source to Japanese Hiragana, click an in-app text field, type `nihongo`, confirm composition and commit; hold `e` for the accent popup. |
| 3 | Web-view app | NEEDS YOU: no test apk available | Only the Master Duel xapk exists in ~/Downloads and it never opened a web view on the path reached. `webview: WKWebView bridge registered` loads. Needs an apk that opens a WebView (any app with a login or help page). |
| 4 | Camera permission prompt | NEEDS YOU | `CameraBridge: registered 30 methods` loads. Steps: run an app that opens the camera, click Allow, confirm preview and that the prompt names the app. TCC untouched. |
| 5 | Microphone permission prompt | NEEDS YOU | `AudioInputBridge: registered 10 methods` loads. Steps: run an app that records, click Allow, confirm level or recording. TCC untouched. |
| 6 | Gamepad | NEEDS YOU | No controller attached. Steps: pair a controller, launch an app, confirm button and stick events and a `gamepad:` connect line. |
| 7 | Audio output | NEEDS YOU (path open, audibility unmeasured) | Line 48 `NativeAudio: registered 43 methods`; line 84 FMOD `org.fmod.FmodAndroidAudioManager` class load. A `sample` of pid 83030 showing `HALC_ProxyIOContext::IOWorkLoop` was observed during the run, not preserved in the committed transcript. Not confirmed audible (locked screen, no capture). Steps: unlocked, launch an app that plays sound, confirm audible output and level. |
| 8 | Video playback | NEEDS YOU: no test apk available | `NativeMedia: registered 17 methods` and VideoToolbox methods load. Needs an apk that plays a video (Master Duel plays none before login). |
| 9 | Rotate (orientation change) | NEEDS YOU | Cmd+R is the View > Rotate item (`cocoa_bridge.mm` around 10325); the locked screen has no menu bar to drive it. Steps: unlocked, press Cmd+R, confirm the window transposes and the log shows the resize and orientation line. |
| 10 | First frame renders on legacy (added) | pass | `masterduel-legacy-language-screen.png`; log lines 85-86 `Mac.apk.ViewCanvasDriver: surfaceChanged 5120x2774` and `Mac.apk.SurfaceView: overlay driver registered 5120x2774`. |

Rows 1, 2, 4, 5, 6, 9 need a person and an unlocked screen; rows 3 and 8 also
need a different apk. Row 7 has path evidence only, so it is not a pass.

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
(broker) pid started in the full log (the committed transcript only has line
58). Master Duel's GMS calls appeared to resolve in-process (`ServiceRegistry:
implicit ... MeasurementBrokerService`, GmsClient "unable to connect"); those
lines were observed in the full log, not preserved in the committed
transcript. Closing it needs an app that makes `SystemServer.launch`
start the broker, or `--gms signin-window` (auth, not run), then
`grep '\[x18\] variant=' ` showing a line per service-host pid.

## Source change

None. `runtime/src/cocoa_bridge.mm` is not changed by this row (the diff in the
working tree there belongs to P3-MODIFIERS and others).
