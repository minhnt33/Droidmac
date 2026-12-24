// P3-MODIFIERS / AC-22 contract: focus-loss release path (V1KeyBindAdapter.releaseAll)
// plus a light source-level check that cocoa_bridge.mm handles modifier flag changes.
package com.macapk.loader;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.List;

public class ModifierReleaseContractTest {
    static int checks = 0;
    static int failures = 0;

    static void check(boolean ok, String name) {
        checks++;
        if (!ok) { failures++; System.out.println("FAIL: " + name); }
    }

    static final int A = 29, B = 30, C = 31;

    static VirtualTouchArbiter held3() {
        VirtualTouchArbiter a = new VirtualTouchArbiter(10);
        a.down(A, 1f, 1f, 1000L);
        a.down(B, 2f, 2f, 1001L);
        a.down(C, 3f, 3f, 1002L);
        return a;
    }

    public static void main(String[] args) throws Exception {
        // 3 held: POINTER_UP, POINTER_UP, UP on one gesture downTime
        VirtualTouchArbiter a = held3();
        long gesture = a.downTime();
        List<VirtualTouchArbiter.Frame> fs = V1KeyBindAdapter.releaseAll(a, 2000L);
        check(fs.size() == 3, "3 held -> 3 frames (one per pointer)");
        if (fs.size() == 3) {
            check(fs.get(0).actionMasked == VirtualTouchArbiter.ACTION_POINTER_UP, "frame0 POINTER_UP");
            check(fs.get(1).actionMasked == VirtualTouchArbiter.ACTION_POINTER_UP, "frame1 POINTER_UP");
            check(fs.get(2).actionMasked == VirtualTouchArbiter.ACTION_UP, "last frame is UP");
            boolean same = true;
            for (VirtualTouchArbiter.Frame f : fs) same &= f.downTime == gesture && gesture != 0L;
            check(same, "all frames share the gesture downTime");
        }
        // arbiter empty afterwards
        check(a.activeCount() == 0, "arbiter empty after releaseAll");
        check(a.activeControlIds().length == 0, "activeControlIds empty after releaseAll");
        // second releaseAll no-op
        check(V1KeyBindAdapter.releaseAll(a, 2001L).isEmpty(), "second releaseAll emits nothing");

        // nothing held
        check(V1KeyBindAdapter.releaseAll(new VirtualTouchArbiter(10), 5L).isEmpty(),
            "releaseAll with nothing held emits nothing");

        // fresh DOWN with new downTime after release
        VirtualTouchArbiter.Frame d = V1KeyBindAdapter.down(a, 10, A, 1f, 1f, 3000L, null);
        check(d != null && d.actionMasked == VirtualTouchArbiter.ACTION_DOWN, "new press after release is a fresh DOWN");
        check(d != null && d.downTime == 3000L && d.downTime != gesture, "fresh gesture has a new downTime");

        // real-input callback not invoked by release
        final int[] calls = {0};
        VirtualTouchArbiter c = new VirtualTouchArbiter(10);
        V1KeyBindAdapter.down(c, 10, A, 1f, 1f, 1L, () -> calls[0]++);
        check(calls[0] == 1, "down() runs the real-input callback once (harness sanity)");
        V1KeyBindAdapter.releaseAll(c, 2L);
        check(calls[0] == 1, "releaseAll does not run the real-input callback");

        // single held pointer -> just UP
        VirtualTouchArbiter s = new VirtualTouchArbiter(10);
        s.down(A, 1f, 1f, 100L);
        List<VirtualTouchArbiter.Frame> one = V1KeyBindAdapter.releaseAll(s, 200L);
        check(one.size() == 1 && one.get(0).actionMasked == VirtualTouchArbiter.ACTION_UP,
            "single held pointer -> exactly one UP");

        // source-level check on cocoa_bridge.mm
        Path src = Paths.get("runtime/src/cocoa_bridge.mm");
        check(Files.exists(src), "runtime/src/cocoa_bridge.mm exists (run from repo root)");
        if (Files.exists(src)) {
            String t = new String(Files.readAllBytes(src), StandardCharsets.UTF_8);
            check(t.contains("flagsChanged:"), "cocoa_bridge.mm overrides flagsChanged:");
            check(t.contains("59") || t.contains("KEYCODE_SHIFT"), "shift keycode (59/KEYCODE_SHIFT) present");
            check(t.contains("113") || t.contains("KEYCODE_CTRL"), "ctrl keycode (113/KEYCODE_CTRL) present");
            check(t.contains("57") || t.contains("KEYCODE_ALT"), "alt keycode (57/KEYCODE_ALT) present");
        }

        if (failures > 0) {
            System.out.println("ModifierReleaseContractTest FAILED (" + failures + " of " + checks + ")");
            System.exit(1);
        }
        System.out.println("ModifierReleaseContractTest OK (" + checks + " checks)");
    }
}
