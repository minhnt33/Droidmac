// Host-JVM replay gate for P3-ARBITER-STREAMS (plain main(), no JUnit).
// Replays interleaved key / joystick / mouse / trackpad-pinch streams through
// TouchDispatcher.ArbiterStreams + the shared VirtualTouchArbiter and asserts
// the guest sees ONE gesture: exactly one ACTION_DOWN and one ACTION_UP, every
// other pointer an ACTION_POINTER_DOWN / ACTION_POINTER_UP.
//   J=/opt/homebrew/opt/openjdk@21/bin; D=$(mktemp -d /tmp/w13t/x.XXXX)
//   $J/javac -nowarn -d $D -sourcepath runtime/java runtime/java/test/ArbiterStreamsReplayTest.java
//   $J/java -cp $D com.macapk.loader.ArbiterStreamsReplayTest
package com.macapk.loader;

import com.macapk.loader.VirtualTouchArbiter.Frame;

import java.util.ArrayList;
import java.util.List;

public final class ArbiterStreamsReplayTest {

    private static final int DOWN = 0, UP = 1, MOVE = 2, CANCEL = 3, PDOWN = 5, PUP = 6;
    private static final int JOY = 100, KEY = 65;
    private static int checks = 0;

    private static void check(boolean ok, String what) {
        checks++;
        if (!ok) throw new AssertionError(what);
    }

    private static final class Replay {
        final VirtualTouchArbiter arb = new VirtualTouchArbiter(8);
        final TouchDispatcher.ArbiterStreams st = new TouchDispatcher.ArbiterStreams(arb);
        final List<Frame> frames = new ArrayList<>();
        long t = 1000;

        void take(List<Frame> fs) { if (fs != null) frames.addAll(fs); }
        void take(Frame f) { if (f != null) frames.add(f); }

        int count(int actionMasked) {
            int n = 0;
            for (Frame f : frames) if (f.actionMasked == actionMasked) n++;
            return n;
        }

        void assertSingleGesture(String name, int expectedDowns) {
            check(count(DOWN) == 1, name + ": exactly one DOWN, got " + count(DOWN));
            check(count(UP) == 1, name + ": exactly one UP, got " + count(UP));
            check(count(PDOWN) == expectedDowns - 1, name + ": POINTER_DOWN count " + count(PDOWN));
            check(count(PUP) == expectedDowns - 1, name + ": POINTER_UP count " + count(PUP));
            check(count(CANCEL) == 0, name + ": no CANCEL");
            check(frames.get(0).actionMasked == DOWN, name + ": first frame is the DOWN");
            check(frames.get(frames.size() - 1).actionMasked == UP, name + ": last frame is the UP");
            long dt = frames.get(0).downTime;
            for (Frame f : frames) check(f.downTime == dt, name + ": one downTime");
            check(arb.activeCount() == 0, name + ": nothing left held");
        }
    }

    private static TrackpadGestureMapper.Motion motion(int action, int index, int[] ids, float[] xs, float[] ys) {
        return new TrackpadGestureMapper.Motion(action, index, 500L, ids, xs, ys);
    }

    /** A trackpad pinch (DOWN, POINTER_DOWN, MOVE, POINTER_UP, UP) while a joystick is held. */
    static void pinchDuringJoystick() {
        Replay r = new Replay();
        r.take(r.arb.down(JOY, 100f, 900f, r.t++));
        int[] one = {0}, two = {0, 1};
        float[] x1 = {400f}, y1 = {400f}, x2 = {400f, 480f}, y2 = {400f, 400f};
        r.take(r.st.trackpad(motion(DOWN, 0, one, x1, y1), r.t++, true, true));
        r.take(r.st.trackpad(motion(PDOWN, 1, two, x2, y2), r.t++, true, true));
        r.take(r.st.trackpad(motion(MOVE, 0, two, x2, y2), r.t++, true, true));
        r.take(r.st.trackpad(motion(PUP, 1, two, x2, y2), r.t++, true, true));
        r.take(r.st.trackpad(motion(UP, 0, one, x1, y1), r.t++, true, true));
        check(r.arb.isActive(JOY), "joystick still held after the pinch");
        r.take(r.arb.up(JOY, r.t++));
        r.assertSingleGesture("pinch during joystick", 3);
    }

    /** The synthesized pinch, joystick released FIRST: the gesture must not end early. */
    static void joystickReleasedBeforePinchEnds() {
        Replay r = new Replay();
        r.take(r.arb.down(JOY, 100f, 900f, r.t++));
        int[] one = {0}, two = {0, 1};
        float[] x1 = {400f}, y1 = {400f}, x2 = {400f, 480f}, y2 = {400f, 400f};
        r.take(r.st.trackpad(motion(DOWN, 0, one, x1, y1), r.t++, true, true));
        r.take(r.st.trackpad(motion(PDOWN, 1, two, x2, y2), r.t++, true, true));
        r.take(r.arb.up(JOY, r.t++));
        r.take(r.st.trackpad(motion(PUP, 1, two, x2, y2), r.t++, true, true));
        r.take(r.st.trackpad(motion(UP, 0, one, x1, y1), r.t++, true, true));
        r.assertSingleGesture("joystick released mid-pinch", 3);
    }

    /** A plain SOURCE_MOUSE click while a key is held. */
    static void mouseClickDuringKey() {
        Replay r = new Replay();
        r.take(r.arb.down(KEY, 200f, 300f, r.t++));
        r.take(r.st.mouse(DOWN, 600f, 500f, r.t++, true, true, true));
        r.take(r.st.mouse(MOVE, 610f, 505f, r.t++, true, true, true));
        r.take(r.st.mouse(UP, 610f, 505f, r.t++, true, true, true));
        check(r.arb.isActive(KEY), "key still held after the click");
        r.take(r.arb.up(KEY, r.t++));
        r.assertSingleGesture("mouse click during key", 2);
        check(r.frames.get(1).actionMasked == PDOWN, "click became an extra pointer");
    }

    /** Key released while the click is still held: the click carries the gesture to its UP. */
    static void keyReleasedBeforeClickEnds() {
        Replay r = new Replay();
        r.take(r.arb.down(KEY, 200f, 300f, r.t++));
        r.take(r.st.mouse(DOWN, 600f, 500f, r.t++, true, true, true));
        r.take(r.arb.up(KEY, r.t++));
        r.take(r.st.mouse(UP, 600f, 500f, r.t++, true, true, true));
        r.assertSingleGesture("key released mid-click", 2);
    }

    /** With nothing held, a SOURCE_MOUSE click is NOT routed (stays a mouse event). */
    static void idleMouseClickNotRouted() {
        Replay r = new Replay();
        check(r.st.mouse(DOWN, 1f, 1f, r.t++, true, true, true) == null, "idle mouse DOWN not routed");
        check(r.st.mouse(UP, 1f, 1f, r.t++, true, true, true) == null, "idle mouse UP not routed");
        check(r.arb.activeCount() == 0, "arbiter untouched");
    }

    /** A finger-class stream with a profile active joins the arbiter even when idle,
     *  so a key pressed mid-stream gets a POINTER_DOWN instead of a second DOWN. */
    static void profileActiveFingerRouted() {
        Replay r = new Replay();
        r.take(r.st.mouse(DOWN, 1f, 1f, r.t++, true, true, false));
        r.take(r.arb.down(KEY, 5f, 5f, r.t++));
        r.take(r.st.mouse(UP, 1f, 1f, r.t++, true, true, false));
        r.take(r.arb.up(KEY, r.t++));
        r.assertSingleGesture("finger with profile", 2);
    }

    /** No profile, no gesture: the pinch and the hold keep their legacy path. */
    static void noProfileNotRouted() {
        Replay r = new Replay();
        check(r.st.pinch(0, 1f, 1f, 2f, 1f, r.t++, true, false) == null, "pinch begin not routed");
        check(r.st.pinch(2, 1f, 1f, 2f, 1f, r.t++, true, false) == null, "pinch end not routed");
        int[] one = {0};
        check(r.st.trackpad(motion(DOWN, 0, one, new float[]{1f}, new float[]{1f}), r.t++, true, false) == null,
            "trackpad DOWN not routed");
    }

    /** A stream routed at its start stays routed after the profile goes away. */
    static void routeLatchedForStreamLifetime() {
        Replay r = new Replay();
        r.take(r.arb.down(KEY, 5f, 5f, r.t++));
        r.take(r.st.pinch(0, 100f, 100f, 180f, 100f, r.t++, true, true));
        r.take(r.st.pinch(1, 90f, 100f, 190f, 100f, r.t++, true, false));
        r.take(r.st.pinch(2, 90f, 100f, 190f, 100f, r.t++, true, false));
        r.take(r.arb.up(KEY, r.t++));
        r.assertSingleGesture("legacy pinch during key", 3);
    }

    /** Overlay/drag ownership (allowed=false) keeps the stream out of the arbiter. */
    static void notAllowedNotRouted() {
        Replay r = new Replay();
        r.take(r.arb.down(KEY, 5f, 5f, r.t++));
        check(r.st.mouse(DOWN, 1f, 1f, r.t++, false, true, true) == null, "mouse not routed when disallowed");
        check(r.st.mouse(UP, 1f, 1f, r.t++, false, true, true) == null, "its UP not routed either");
        check(r.arb.activeCount() == 1, "only the key held");
    }

    /** A cancelled trackpad hold alone: one CANCEL, nothing held. With a key held:
     *  only the trackpad pointers are lifted and the key's gesture survives. */
    static void trackpadCancel() {
        Replay r = new Replay();
        r.take(r.arb.down(KEY, 5f, 5f, r.t++));
        int[] one = {0};
        float[] x = {9f}, y = {9f};
        r.take(r.st.trackpad(motion(DOWN, 0, one, x, y), r.t++, true, true));
        r.take(r.st.trackpad(motion(TrackpadGestureMapper.ACTION_CANCEL, 0, one, x, y), r.t++, true, true));
        check(r.arb.activeControlIds().length == 1 && r.arb.isActive(KEY), "key survives a trackpad cancel");
        check(r.count(CANCEL) == 0, "no CANCEL while another source holds a pointer");
        r.take(r.arb.up(KEY, r.t++));
        r.assertSingleGesture("trackpad cancel during key", 2);

        Replay s = new Replay();
        s.take(s.st.trackpad(motion(DOWN, 0, one, x, y), s.t++, true, true));
        s.take(s.st.trackpad(motion(TrackpadGestureMapper.ACTION_CANCEL, 0, one, x, y), s.t++, true, true));
        check(s.count(CANCEL) == 1 && s.count(DOWN) == 1, "lone hold cancel yields DOWN then CANCEL");
        check(s.arb.activeCount() == 0, "cancel frees the slot");
    }

    public static void main(String[] args) {
        pinchDuringJoystick();
        joystickReleasedBeforePinchEnds();
        mouseClickDuringKey();
        keyReleasedBeforeClickEnds();
        idleMouseClickNotRouted();
        profileActiveFingerRouted();
        noProfileNotRouted();
        routeLatchedForStreamLifetime();
        notAllowedNotRouted();
        trackpadCancel();
        System.out.println("ArbiterStreamsReplayTest: " + checks + " checks passed");
    }
}
