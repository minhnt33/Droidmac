package com.macapk.loader;

import com.macapk.loader.VirtualTouchArbiter.Frame;
import com.macapk.loader.controls.AimControl;

import java.util.ArrayList;
import java.util.List;

import android.view.MotionEvent;
import android.view.View;

/** Host gate for P3-CONTROLS-AIM: replays `mouserel`, a left click and scroll. */
public class AimControlTest {
    static int failures;

    static void check(boolean ok, String what) {
        System.out.println((ok ? "PASS " : "FAIL ") + what);
        if (!ok) failures++;
    }

    static List<Frame> replay(AimControl aim, String line, long now) {
        float[] d = VirtualTouchArbiter.parseMouseRel(line.split(" "));
        return aim.mouseRel(d[0], d[1], now);
    }

    static int count(List<Frame> fs, int action) {
        int n = 0;
        for (Frame f : fs) if (f.actionMasked == action) n++;
        return n;
    }

    public static void main(String[] args) {
        VirtualTouchArbiter arb = new VirtualTouchArbiter(8);
        TouchDispatcher.ArbiterStreams streams = new TouchDispatcher.ArbiterStreams(arb);
        AimControl.PinchSink sink = (ph, x0, y0, x1, y1, now) -> streams.pinch(ph, x0, y0, x1, y1, now, true, false);
        AimControl aim = new AimControl(arb, 1000f, 500f, 2f);

        check(replay(aim, "mouserel 5 5", 1L).isEmpty(), "mouserel before capture engages nothing");
        aim.setEngaged(true, 2L);

        List<Frame> a = replay(aim, "mouserel 10 -5", 10L);
        check(count(a, VirtualTouchArbiter.ACTION_DOWN) == 1 && count(a, VirtualTouchArbiter.ACTION_MOVE) == 1,
            "first mouserel is one DOWN then one MOVE");
        check(arb.activeCount() == 1, "aim holds exactly one pointer");
        check(aim.x() == 520f && aim.y() == 240f, "aim position = centre + delta * sensitivity");
        List<Frame> b = replay(aim, "mouserel 3 3", 20L);
        check(b.size() == 1 && b.get(0).actionMasked == VirtualTouchArbiter.ACTION_MOVE && b.get(0).pointerCount() == 1,
            "later mouserel is one single-pointer MOVE, never a new DOWN");
        replay(aim, "mouserel 100000 -100000", 30L);
        check(aim.x() == 1000f && aim.y() == 0f, "aim is clamped to the surface");

        Frame fire = aim.fire(true, 40L);
        check(fire != null && fire.actionMasked == VirtualTouchArbiter.ACTION_POINTER_DOWN && fire.pointerCount() == 2,
            "left click while aiming is a POINTER_DOWN of a second pointer");
        check(aim.fire(true, 41L) == null, "a repeated press adds no pointer");
        List<Frame> m = replay(aim, "mouserel -10 0", 50L);
        check(m.size() == 1 && m.get(0).pointerCount() == 2, "aim keeps moving while firing, both pointers present");
        Frame release = aim.fire(false, 60L);
        check(release != null && release.actionMasked == VirtualTouchArbiter.ACTION_POINTER_UP, "release is a POINTER_UP");
        check(arb.activeCount() == 1 && aim.isAiming(), "aim pointer survives the click");

        List<Frame> pinch = aim.scroll(1f, 300f, 200f, 100L, sink);
        check(pinch != null && count(pinch, VirtualTouchArbiter.ACTION_POINTER_DOWN) == 2
                && count(pinch, VirtualTouchArbiter.ACTION_MOVE) == 1, "scroll adds the two pinch pointers as POINTER_DOWNs, never a new DOWN");
        Frame last = pinch.get(pinch.size() - 1);
        int ia = -1, ib = -1;
        for (int i = 0; i < last.pointerCount(); i++) {
            if (last.controlIds[i] == TouchDispatcher.ArbiterStreams.PINCH_A) ia = i;
            if (last.controlIds[i] == TouchDispatcher.ArbiterStreams.PINCH_B) ib = i;
        }
        check(ia >= 0 && ib >= 0, "pinch uses the shared pinch stream ids");
        check(ia >= 0 && ib >= 0 && (last.xs[ia] + last.xs[ib]) / 2f == 300f
                && last.ys[ia] == 200f && last.ys[ib] == 200f, "pinch is centred on the cursor");
        float span0 = last.xs[ib] - last.xs[ia];
        List<Frame> more = aim.scroll(2f, 300f, 200f, 110L, sink);
        Frame l2 = more.get(more.size() - 1);
        check(l2.xs[ib] - l2.xs[ia] > span0, "positive scroll spreads, negative narrows");
        check(aim.tick(120L, sink).isEmpty() && aim.isPinching(), "pinch stays open while scrolling");
        List<Frame> end = aim.tick(110L + AimControl.PINCH_IDLE_MS, sink);
        check(!aim.isPinching() && count(end, VirtualTouchArbiter.ACTION_POINTER_UP) >= 1, "idle ends the pinch");
        check(arb.activeCount() == 1, "only the aim pointer is left after the pinch");

        List<Frame> off = aim.setEngaged(false, 300L);
        check(arb.activeCount() == 0 && count(off, VirtualTouchArbiter.ACTION_UP) == 1, "capture freed lifts the aim pointer");
        check(aim.fire(true, 310L) == null, "no fire once capture is freed");

        routing();
        System.exit(failures == 0 ? 0 : 1);
    }

    static class CapView extends View {
        int events;
        CapView() { super((android.content.Context) null); }
        @Override public boolean onCapturedPointerEvent(MotionEvent e) { events++; return true; }
    }

    /** Who gets captured deltas: an app View alone, else host aim; the app wins. */
    static void routing() {
        View.macapkSetCaptureHost(on -> { });
        TouchDispatcher.macapkNoteSurfaceSize(1000, 500);
        VirtualTouchArbiter arb = TouchDispatcher.macapkArbiter();
        CapView v = new CapView();

        v.requestPointerCapture();
        TouchDispatcher.macapkCapturedMotion(4f, 4f);
        check(v.events == 1 && arb.activeCount() == 0 && !TouchDispatcher.macapkIsAimEnabled(),
            "app-owned capture: View gets the delta, aim injects no touch");
        v.releasePointerCapture();

        TouchDispatcher.macapkAimEngage();
        TouchDispatcher.macapkCapturedMotion(4f, 4f);
        check(v.events == 1 && arb.activeCount() == 1, "host aim: one aim pointer, no onCapturedPointerEvent");

        v.requestPointerCapture();
        TouchDispatcher.macapkCapturedMotion(4f, 4f);
        check(v.events == 2 && arb.activeCount() == 0 && !TouchDispatcher.macapkIsAimEnabled(),
            "app request during host aim: aim lifted, View gets the events");
        v.releasePointerCapture();

        TouchDispatcher.macapkAimEngage();
        TouchDispatcher.macapkCapturedMotion(1f, 1f);
        TouchDispatcher.macapkAimDisengage();
        check(arb.activeCount() == 0, "releasing host aim lifts its pointers");
    }
}
