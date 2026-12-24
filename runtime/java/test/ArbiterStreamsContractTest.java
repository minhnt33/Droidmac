package com.macapk.loader;

import com.macapk.loader.VirtualTouchArbiter.Frame;
import java.util.ArrayList;
import java.util.List;

/**
 * Contract test for TouchDispatcher.ArbiterStreams over VirtualTouchArbiter.
 * Contract: pinch/trackpad/mouse streams join the arbiter's single gesture; a
 * held key/joystick plus a stream yields ONE ACTION_DOWN and ONE ACTION_UP; a
 * plain SOURCE_MOUSE click joins only an already-open gesture.
 */
public final class ArbiterStreamsContractTest {
    private static int checks = 0;

    private static void check(boolean ok, String what) {
        checks++;
        if (!ok) { System.out.println("FAIL: " + what); System.exit(1); }
    }

    private static final int HOLDER = 1000;   // a held key / joystick control id
    private static final int DOWN = VirtualTouchArbiter.ACTION_DOWN;
    private static final int UP = VirtualTouchArbiter.ACTION_UP;
    private static final int PDOWN = VirtualTouchArbiter.ACTION_POINTER_DOWN;
    private static final int PUP = VirtualTouchArbiter.ACTION_POINTER_UP;

    private static void tally(List<Frame> all, Frame f) { if (f != null) all.add(f); }
    private static void tally(List<Frame> all, List<Frame> fs) {
        if (fs != null) all.addAll(fs);
    }
    private static int count(List<Frame> all, int masked) {
        int n = 0;
        for (Frame f : all) if (f.actionMasked == masked) n++;
        return n;
    }

    public static void main(String[] args) {
        // (1) pinch and trackpad pinch during a held joystick: one DOWN, one UP.
        {
            VirtualTouchArbiter arb = new VirtualTouchArbiter(8);
            TouchDispatcher.ArbiterStreams s = new TouchDispatcher.ArbiterStreams(arb);
            List<Frame> all = new ArrayList<>();
            tally(all, arb.down(HOLDER, 100f, 100f, 1L));
            List<Frame> p0 = s.pinch(0, 300f, 300f, 400f, 400f, 2L, true, true);
            check(p0 != null, "pinch begin during open gesture is routed");
            check(p0.size() == 2 && p0.get(0).actionMasked == PDOWN && p0.get(1).actionMasked == PDOWN,
                "pinch begin yields two POINTER_DOWN");
            tally(all, p0);
            tally(all, s.pinch(1, 310f, 310f, 420f, 420f, 3L, true, true));
            List<Frame> pe = s.pinch(2, 310f, 310f, 420f, 420f, 4L, true, true);
            check(pe != null && pe.size() == 2 && pe.get(0).actionMasked == PUP
                && pe.get(1).actionMasked == PUP, "pinch end yields two POINTER_UP");
            tally(all, pe);
            // trackpad pinch during the same held joystick
            tally(all, s.trackpad(new TrackpadGestureMapper.Motion(DOWN, 0, 5L, 5L,
                new int[]{0}, new float[]{500f}, new float[]{500f}), 5L, true, true));
            tally(all, s.trackpad(new TrackpadGestureMapper.Motion(PDOWN, 1, 5L, 6L,
                new int[]{0, 1}, new float[]{500f, 600f}, new float[]{500f, 600f}), 6L, true, true));
            tally(all, s.trackpad(new TrackpadGestureMapper.Motion(PUP, 1, 5L, 7L,
                new int[]{0, 1}, new float[]{500f, 600f}, new float[]{500f, 600f}), 7L, true, true));
            tally(all, s.trackpad(new TrackpadGestureMapper.Motion(UP, 0, 5L, 8L,
                new int[]{0}, new float[]{500f}, new float[]{500f}), 8L, true, true));
            check(count(all, DOWN) == 1, "exactly one DOWN across joystick+pinch+trackpad");
            check(count(all, UP) == 0, "no UP while the joystick is still held");
            tally(all, arb.up(HOLDER, 9L));
            check(count(all, DOWN) == 1 && count(all, UP) == 1, "single DOWN and single UP overall");
            check(arb.activeCount() == 0, "gesture fully closed");
        }

        // (2) mouse click during a held key: extra pointer, one DOWN / one UP.
        {
            VirtualTouchArbiter arb = new VirtualTouchArbiter(8);
            TouchDispatcher.ArbiterStreams s = new TouchDispatcher.ArbiterStreams(arb);
            List<Frame> all = new ArrayList<>();
            tally(all, arb.down(HOLDER, 10f, 10f, 1L));
            List<Frame> d = s.mouse(DOWN, 50f, 60f, 2L, true, true, true);
            check(d != null && d.size() == 1 && d.get(0).actionMasked == PDOWN,
                "SOURCE_MOUSE click during held key is POINTER_DOWN");
            tally(all, d);
            List<Frame> u = s.mouse(UP, 50f, 60f, 3L, true, true, true);
            check(u != null && u.size() == 1 && u.get(0).actionMasked == PUP,
                "mouse release is POINTER_UP while key still held");
            tally(all, u);
            tally(all, arb.up(HOLDER, 4L));
            check(count(all, DOWN) == 1 && count(all, UP) == 1, "mouse+key: single DOWN and UP");
        }

        // (3) idle SOURCE_MOUSE click, nothing open, is not routed.
        {
            VirtualTouchArbiter arb = new VirtualTouchArbiter(8);
            TouchDispatcher.ArbiterStreams s = new TouchDispatcher.ArbiterStreams(arb);
            check(s.mouse(DOWN, 5f, 5f, 1L, true, true, true) == null, "idle mouse click not routed");
            check(s.mouse(UP, 5f, 5f, 2L, true, true, true) == null, "its release not routed either");
            check(arb.activeCount() == 0, "arbiter untouched by idle mouse click");
        }

        // (4) no active profile and nothing open: streams are not routed.
        {
            VirtualTouchArbiter arb = new VirtualTouchArbiter(8);
            TouchDispatcher.ArbiterStreams s = new TouchDispatcher.ArbiterStreams(arb);
            check(s.mouse(DOWN, 5f, 5f, 1L, true, false, false) == null, "mouse not routed without profile");
            check(s.pinch(0, 1f, 1f, 2f, 2f, 2L, true, false) == null, "pinch not routed without profile");
            check(s.trackpad(new TrackpadGestureMapper.Motion(DOWN, 0, 3L, 3L,
                new int[]{0}, new float[]{1f}, new float[]{1f}), 3L, true, false) == null,
                "trackpad not routed without profile");
            check(arb.activeCount() == 0, "arbiter untouched without profile");
        }

        // (5) holder released before the extra stream ends: no early UP.
        {
            VirtualTouchArbiter arb = new VirtualTouchArbiter(8);
            TouchDispatcher.ArbiterStreams s = new TouchDispatcher.ArbiterStreams(arb);
            List<Frame> all = new ArrayList<>();
            tally(all, arb.down(HOLDER, 10f, 10f, 1L));
            tally(all, s.mouse(DOWN, 50f, 60f, 2L, true, true, true));
            Frame holderUp = arb.up(HOLDER, 3L);
            check(holderUp != null && holderUp.actionMasked == PUP, "holder release is POINTER_UP, not UP");
            tally(all, holderUp);
            check(count(all, UP) == 0, "no early UP while mouse pointer still down");
            tally(all, s.mouse(UP, 50f, 60f, 4L, true, true, true));
            check(count(all, DOWN) == 1 && count(all, UP) == 1, "final mouse release emits the single UP");
        }

        System.out.println("ArbiterStreamsContractTest OK (" + checks + " checks)");
    }
}
