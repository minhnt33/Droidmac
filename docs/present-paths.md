# Present paths and the shared frame-time counter

P4-PRESENT-PATHS (AC-29). Every way a frame reaches the display, and where each one
increments the shared counter in `runtime/src/frame_stats.h`. Line numbers are as of this
change; `cocoa_bridge.mm` is edited by parallel work, so locate by the quoted symbol.

## The counter

`macapk::frame_stats` keeps one lock-free row per path (`Gles`, `Vulkan`, `Skia`):
frame count, plus the interval between consecutive frames (avg / max / last, ms).
Intervals above 1 s are idle pauses and are counted in `idle_gaps`, not in avg/max.

- First frame of a path always logs `[frame-stats] first present path=<gles|vulkan|skia>`.
- `MACAPK_FRAME_STATS=1` adds `[frame-stats] path=<p> n=<N> avg=.. max=.. last=.. (ms)`
  every 300 frames.
- `macapk_frame_stats_note(int source)` (`angle_glue.cpp:996`, exported `T` symbol of
  `macapk-runtime`) is the entry for callers outside `angle_glue.cpp`. The Skia dylib
  resolves it with `dlsym`, because a header-only table included in a second image would
  be a second table.

## The three paths

### 1. GLES via ANGLE: counted

- Frame boundary: `macapk::AngleEndFrame` (`runtime/src/angle_glue.cpp:760`), called by
  `runtime/src/cocoa_bridge.mm:15111` (`if (beganAngleFrame) macapk::AngleEndFrame();`).
- Present: `eglSwapBuffers(g_display, g_surface)` at `angle_glue.cpp:989`; ANGLE's Metal
  back end presents the drawable inside it.
- Counter: `angle_glue.cpp:988`, `frame_stats::Note(Source::Gles)` directly before the swap.
  A tick the Java `GLSurfaceView` withheld (`withheld`, set at `angle_glue.cpp:808`)
  draws nothing and is not counted.

### 2. Vulkan via MoltenVK: counted at the acquire

- The guest renders with MoltenVK into the `CAMetalLayer` `g_unity_layer`. MoltenVK
  calls `presentDrawable` itself, inside its own library, so the runtime cannot wrap the
  present. The one host-visible per-frame event is the drawable acquire: every frame
  goes through the swizzled `-[CAMetalLayer nextDrawable]`,
  `macapk_bounded_nextDrawable` (`cocoa_bridge.mm:1270`).
- The decoupled path (`CocoaDecouplePresentTick`, `cocoa_bridge.mm:2385`, real present at
  `:2451` `[cb presentDrawable:d]`) also acquires through `[g_unity_layer nextDrawable]`
  (`:2439`), so it reaches the same swizzle and is counted once by the same call.
- Counter: `cocoa_bridge.mm:1279`, `frame_stats::NoteVulkanAcquire(self, g_unity_layer,
  macapk::AngleBoundLayer())`, after `MacapkLayerCaptureOnDrawable`. It counts only when
  the acquired layer is `g_unity_layer` (`cocoa_bridge.mm:493`) AND is not the layer ANGLE
  is bound to (`AngleBoundLayer()`, `angle_glue.cpp:727`, set at `:512` and `:611`).
- Why that predicate: `ANGLE_DEFAULT_PLATFORM=vulkan` (`cocoa_bridge.mm:1552-1554`,
  comment `:1131-1135`) routes ANGLE's GLES through MoltenVK into this same swizzled
  acquire. Such a frame is already counted as `Gles` by `AngleEndFrame`, so it must not
  also count as `Vulkan`. Comparing against the ANGLE-bound layer is exact: it excludes
  ANGLE's frames even if ANGLE renders into `g_unity_layer` itself, and it does not
  depend on thread timing (ANGLE may defer its next acquire past `eglSwapBuffers`, so a
  thread-local "inside the swap" flag would miss it). The env flag alone
  (`kNativeEglVulkan`, `:13657`) was rejected: it is true for both ANGLE-GLES and
  guest-Vulkan processes.
- Limit: a native-EGL guest that has no `AngleInit` layer but renders GLES through
  ANGLE-Vulkan into `g_unity_layer` is indistinguishable here from guest Vulkan and counts
  as `Vulkan`. An acquire stands in for a present; a drawable acquired and never presented
  over-counts by that much.

### 3. Skia Metal: counted

- Skia's Metal context is offscreen (AGSL shaders, ImageFilter DAGs): there is no layer
  and no `presentDrawable`. The frame's hand-off to the host is the GPU readback,
  `GpuTarget.read` in `runtime/java/com/macapk/graphics/MacApkSkia.java:251`, whose pixels
  then go to the window through `CocoaPresentBitmapFrom` (`cocoa_bridge.mm:7979`).
- Counter: `MacApkSkia.java:255` calls `NativeSkiaMetal.notePresent()`
  (`NativeSkiaMetal.java:13`), implemented at `runtime/src/skia_metal_bridge.mm:64`, which
  forwards to `macapk_frame_stats_note(Skia)`. With no runtime loaded (bare-JVM pixel
  check) `dlsym` finds nothing and the call is a no-op.

## Known over-count

- Vulkan counts drawable acquires (`macapk_bounded_nextDrawable`), not presents. An acquire
  that is never presented still increments the row, so a frame the app abandons inflates it.
- Skia counts at the GPU readback (`GpuTarget.read`), so an offscreen readback that never
  reaches the window (for example a bitmap snapshot) also increments the row.
- Treat both rows as an upper bound on presented frames, not an exact count.

## Other presenters (not separate counter rows)

- `CocoaPresentBitmapFrom` (`cocoa_bridge.mm:7979`) uploads Java-canvas ARGB pixels to a
  layer. It is the display half of path 3 and of software-rendered apps; software apps
  have no row.
- `CocoaDecouplePresentTick` is the runtime's own present for guest offscreen output; see
  path 2.

## Verification

Host gate (runs here, no app needed): `bash runtime/test/frame_stats/run.sh` proves the
counter maths, that each of the three sources increments its own row, concurrency, and
that the GLES and Skia hook sites exist in source.

NEEDS YOU (live launch check; no dev app is launchable here):

1. Build a dev app (not `/Applications/Droidmac.app`) and launch a GLES APK, a Vulkan
   APK and a Skia/Compose APK in turn with `MACAPK_FRAME_STATS=1`.
2. In each run's stderr log expect `[frame-stats] first present path=gles` (GLES app),
   `path=vulkan` (Vulkan app) and
   `path=skia` (an app that draws through Skia Metal), then `n=300` summaries with a
   plausible avg (about 16.7 ms at 60 Hz).
3. Pass: each app logs its own path; a GLES-only app logs no `vulkan`/`skia` rows.
