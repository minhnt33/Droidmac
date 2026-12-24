// P3-CONTROLS-AIM / AC-23 contract test, derived from the task row: replay with
// `mouserel` moves exactly one pointer; a left click while aiming adds a pointer
// (POINTER_DOWN, never a second ACTION_DOWN); scroll gives a 2-pointer pinch
// centred on the cursor. Routing (orchestrator design decision): aim is
// host-initiated only; an app View holding pointer capture gets the deltas alone.
package com.macapk.loader;

import com.macapk.loader.controls.AimControl;
import com.macapk.loader.VirtualTouchArbiter.Frame;
import android.view.MotionEvent;
import android.view.View;

import java.util.List;

public class AimControlContractTest {
    static int checks = 0;
    static int failures = 0;

    static void check(boolean ok, String name) {
        checks++;
        if (!ok) { failures++; System.out.println("FAIL: " + name); }
    }

    static class Probe extends View {
        int events = 0;
        Probe() { super(null); }
        @Override public boolean onCapturedPointerEvent(MotionEvent e) { events++; return true; }
    }

    static boolean has(int[] a, int v) {
        for (int x : a) if (x == v) return true;
        return false;
    }

    static final float W = 1000f, H = 500f;

    public static void main(String[] args) throws Exception {
        View.macapkSetCaptureHost(on -> { });
        try {
            aimMovesOnePointer();
            clickAddsPointer();
            scrollPinch();
            routing();
            disengageLifts();
        } finally {
            View.macapkSetCaptureHost(null);
        }
        if (failures > 0) {
            System.out.println("AimControlContractTest FAILED (" + failures + " of " + checks + ")");
            System.exit(1);
        }
        System.out.println("AimControlContractTest OK (" + checks + " checks)");
    }

    // 1. mouserel replay while aiming moves exactly one pointer, clamped to the surface.
    static void aimMovesOnePointer() {
        VirtualTouchArbiter arb = new VirtualTouchArbiter(8);
        AimControl c = new AimControl(arb, W, H, 1f);
        c.setEngaged(true, 1000L);
        float[] d1 = VirtualTouchArbiter.parseMouseRel(new String[] {"mouserel", "5", "3"});
        List<Frame> f1 = c.mouseRel(d1[0], d1[1], 1001L);
        check(!f1.isEmpty() && f1.get(0).actionMasked == VirtualTouchArbiter.ACTION_DOWN,
            "first mouserel puts the aim pointer DOWN");
        check(c.isAiming() && arb.activeCount() == 1, "aiming holds exactly one pointer after first motion");
        Frame last1 = f1.get(f1.size() - 1);
        check(last1.actionMasked == VirtualTouchArbiter.ACTION_MOVE, "first motion ends in a MOVE");

        int downs = 0, moves = 0, maxCount = 0;
        for (int i = 0; i < 6; i++) {
            float[] d = VirtualTouchArbiter.parseMouseRel(new String[] {"mouserel", "4", "-2"});
            for (Frame f : c.mouseRel(d[0], d[1], 1010L + i)) {
                if (f.actionMasked == VirtualTouchArbiter.ACTION_DOWN
                        || f.actionMasked == VirtualTouchArbiter.ACTION_POINTER_DOWN) downs++;
                if (f.actionMasked == VirtualTouchArbiter.ACTION_MOVE) moves++;
                maxCount = Math.max(maxCount, f.pointerCount());
            }
        }
        check(downs == 0, "later mouserel frames never add a DOWN");
        check(moves >= 6, "each later mouserel yields a MOVE");
        check(maxCount == 1 && arb.activeCount() == 1, "pointer count stays 1 across the replay");

        c.mouseRel(1e6f, 1e6f, 1100L);
        check(c.x() <= W && c.y() <= H, "huge positive delta clamps to the surface");
        c.mouseRel(-1e7f, -1e7f, 1101L);
        check(c.x() >= 0f && c.y() >= 0f, "huge negative delta clamps to the surface");
    }

    // 2. Left click while aiming: POINTER_DOWN of a second pointer, never a second ACTION_DOWN.
    static void clickAddsPointer() {
        VirtualTouchArbiter arb = new VirtualTouchArbiter(8);
        AimControl c = new AimControl(arb, W, H, 1f);
        c.setEngaged(true, 2000L);
        c.mouseRel(2f, 2f, 2001L);
        Frame down = c.fire(true, 2002L);
        check(down != null && down.actionMasked == VirtualTouchArbiter.ACTION_POINTER_DOWN,
            "click while aiming is POINTER_DOWN, not ACTION_DOWN");
        check(down != null && down.pointerCount() == 2 && arb.activeCount() == 2,
            "click adds a second pointer");
        Frame up = c.fire(false, 2003L);
        check(up != null && up.actionMasked == VirtualTouchArbiter.ACTION_POINTER_UP,
            "release is POINTER_UP");
        check(arb.activeCount() == 1 && arb.isActive(AimControl.AIM_ID),
            "aim pointer still down after the click releases");
    }

    // 3. Scroll while aiming: 2-pointer pinch centred on the cursor; ends after the idle timeout.
    static void scrollPinch() {
        VirtualTouchArbiter arb = new VirtualTouchArbiter(8);
        TouchDispatcher.ArbiterStreams streams = new TouchDispatcher.ArbiterStreams(arb);
        AimControl.PinchSink sink = (ph, x0, y0, x1, y1, now) -> streams.pinch(ph, x0, y0, x1, y1, now, true, false);
        AimControl c = new AimControl(arb, W, H, 1f);
        c.setEngaged(true, 3000L);
        c.mouseRel(1f, 1f, 3001L);
        final float cx = 500f, cy = 250f;
        List<Frame> out = c.scroll(1f, cx, cy, 3010L, sink);
        check(out != null && !out.isEmpty(), "scroll while aiming yields frames");
        Frame last = out.get(out.size() - 1);
        int pinchPtrs = 0;
        float sx = 0, sy = 0;
        for (int i = 0; i < last.pointerCount(); i++) {
            int id = last.controlIds[i];
            if (id == TouchDispatcher.ArbiterStreams.PINCH_A || id == TouchDispatcher.ArbiterStreams.PINCH_B) {
                pinchPtrs++; sx += last.xs[i]; sy += last.ys[i];
            }
        }
        check(pinchPtrs == 2, "scroll produces a 2-pointer pinch");
        check(pinchPtrs == 2 && Math.abs(sx / 2f - cx) < 0.5f && Math.abs(sy / 2f - cy) < 0.5f,
            "pinch midpoint equals the cursor position");
        check(c.isPinching(), "pinch is active right after scroll");

        check(c.tick(3010L + AimControl.PINCH_IDLE_MS - 1, sink).isEmpty() && c.isPinching(),
            "pinch survives before the idle timeout");
        List<Frame> end = c.tick(3010L + AimControl.PINCH_IDLE_MS, sink);
        check(!end.isEmpty(), "tick after the idle timeout emits the pinch end");
        check(!arb.isActive(TouchDispatcher.ArbiterStreams.PINCH_A)
            && !arb.isActive(TouchDispatcher.ArbiterStreams.PINCH_B), "pinch pointers are UP after idle timeout");
        check(!c.isPinching(), "control reports the pinch ended");
        check(arb.isActive(AimControl.AIM_ID), "aim pointer survives the pinch ending");
    }

    // 4. Routing between an app capture owner and host aim.
    static void routing() {
        VirtualTouchArbiter arb = TouchDispatcher.macapkArbiter();
        TouchDispatcher.macapkNoteSurfaceSize(1000, 500);
        TouchDispatcher.macapkAimDisengage();
        arb.reset();

        // app-owned capture: view gets deltas, zero aim frames
        Probe p = new Probe();
        p.requestPointerCapture();
        TouchDispatcher.macapkCapturedMotion(3f, 4f);
        TouchDispatcher.macapkCapturedMotion(3f, 4f);
        check(p.events == 2, "app-owned capture: View receives every delta");
        check(arb.activeCount() == 0 && !arb.isActive(AimControl.AIM_ID), "app-owned capture: zero aim frames");
        check(!TouchDispatcher.macapkIsAimEnabled(), "app-owned capture: aim stays off");

        // host aim: aim frames, zero onCapturedPointerEvent
        p.releasePointerCapture();
        TouchDispatcher.macapkAimEngage();
        check(TouchDispatcher.macapkIsAimEnabled(), "host engage turns aim on");
        int before = p.events;
        TouchDispatcher.macapkCapturedMotion(3f, 4f);
        TouchDispatcher.macapkCapturedMotion(3f, 4f);
        check(arb.isActive(AimControl.AIM_ID) && arb.activeCount() == 1, "host aim: one aim pointer is down");
        check(p.events == before, "host aim: no onCapturedPointerEvent delivery");

        // app request during host aim: aim lifted, View gets subsequent deltas
        Probe q = new Probe();
        q.requestPointerCapture();
        TouchDispatcher.macapkCapturedMotion(1f, 1f);
        check(q.events >= 1, "app request during host aim: View gets subsequent deltas");
        check(arb.activeCount() == 0 && !arb.isActive(AimControl.AIM_ID),
            "app request during host aim: aim pointers lifted");
        check(!TouchDispatcher.macapkIsAimEnabled(), "app request during host aim: aim disengaged");
        q.releasePointerCapture();
        arb.reset();
    }

    // 5. Disengage lifts every aim pointer.
    static void disengageLifts() {
        VirtualTouchArbiter arb = new VirtualTouchArbiter(8);
        AimControl c = new AimControl(arb, W, H, 1f);
        c.setEngaged(true, 5000L);
        c.mouseRel(2f, 2f, 5001L);
        c.fire(true, 5002L);
        check(arb.activeCount() == 2, "precondition: aim + fire pointers down");
        List<Frame> out = c.setEngaged(false, 5003L);
        check(!out.isEmpty(), "disengage emits lifting frames");
        check(arb.activeCount() == 0, "disengage leaves no stuck pointer");
        check(!c.isAiming() && !c.isEngaged(), "control reports not aiming / not engaged");

        // dispatcher level
        VirtualTouchArbiter sa = TouchDispatcher.macapkArbiter();
        sa.reset();
        TouchDispatcher.macapkNoteSurfaceSize(1000, 500);
        TouchDispatcher.macapkAimEngage();
        TouchDispatcher.macapkCapturedMotion(2f, 2f);
        check(sa.activeCount() == 1, "dispatcher: aim pointer down before disengage");
        TouchDispatcher.macapkAimDisengage();
        check(sa.activeCount() == 0 && !TouchDispatcher.macapkIsAimEnabled(),
            "dispatcher: disengage lifts all aim pointers");
        sa.reset();
    }
}
