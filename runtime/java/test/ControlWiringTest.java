package com.macapk.loader;

import com.macapk.loader.controls.JoystickControl;
import com.macapk.loader.controls.SkillCastControl;
import com.macapk.loader.controls.TapControls;

import java.util.ArrayDeque;
import java.util.List;

import org.json.JSONObject;

/** The pieces TouchDispatcher wires for profile controls: pump survival, the
 *  surface-fraction profile entries, and the idle-after-teardown contract. */
public final class ControlWiringTest {
    private static void check(boolean ok, String what) {
        if (!ok) throw new AssertionError(what);
    }

    private static final class Sched implements ArbiterTickPump.Scheduler {
        final ArrayDeque<Runnable> q = new ArrayDeque<>();
        public void postDelayed(Runnable r, long d) { q.add(r); }
        boolean runOne() {
            Runnable r = q.poll();
            if (r == null) return false;
            r.run();
            return true;
        }
    }

    private static void pumpSurvivesThrowingSink() {
        Sched s = new Sched();
        int[] calls = {0};
        ArbiterTickPump p = new ArbiterTickPump(s, () -> calls[0] < 3,
            now -> { calls[0]++; throw new IllegalStateException("bad tick"); }, () -> 0L);
        p.ensureRunning();
        while (s.runOne()) { }
        check(calls[0] == 3, "sink kept being called after a throw, got " + calls[0]);
        check(!p.isRunning(), "pump idles once needsTicks is false");
    }

    private static void teardownLetsPumpIdle() {
        VirtualTouchArbiter a = new VirtualTouchArbiter(8);
        TapControls turbo = TapControls.turbo(a, 7, 40, 100f, 100f, 10f, 20L);
        turbo.attach();
        turbo.keyDown(40, 0L);
        check(turbo.isKeyHeld(), "turbo key held");
        turbo.detach();
        turbo.releaseAll(5L);
        a.reset();
        check(!turbo.isKeyHeld() && a.activeCount() == 0, "nothing pending after teardown");
        check(a.tick(1000L).isEmpty(), "detached control no longer ticks");
    }

    private static void joystickFromProfile() throws Exception {
        VirtualTouchArbiter a = new VirtualTouchArbiter(8);
        JSONObject o = new JSONObject("{\"type\":\"joystick\",\"cx\":0.25,\"cy\":0.5,\"radius\":0.5,"
            + "\"up\":51,\"down\":47,\"left\":29,\"right\":32}");
        JoystickControl j = JoystickControl.fromJson(o, a, 1000, 400, 0x20000003);
        check(j != null && j.controlId() == 0x20000003, "built with dispatcher id");
        check(j.x() == 250f && j.y() == 200f, "centre scaled by surface, got " + j.x() + "," + j.y());
        j.attach();
        VirtualTouchArbiter.Frame down = j.keyDown(32, 0L);
        check(down != null && down.actionMasked == VirtualTouchArbiter.ACTION_DOWN, "DOWN at centre");
        List<VirtualTouchArbiter.Frame> t = a.tick(16L);
        check(t.size() == 1 && t.get(0).actionMasked == VirtualTouchArbiter.ACTION_MOVE, "MOVE");
        check(t.get(0).xs[0] > 250f && Math.abs(t.get(0).ys[0] - 200f) < 1e-3f, "moves toward RIGHT");
        check(Math.abs(j.target()[0] - 450f) < 1e-3f, "radius is a fraction of the shorter side (200px)");
        VirtualTouchArbiter.Frame up = j.keyUp(32, 32L);
        check(up != null && up.actionMasked == VirtualTouchArbiter.ACTION_UP, "UP on last key");
        j.detach();
        check(JoystickControl.fromJson(new JSONObject("{\"type\":\"tap\"}"), a, 10, 10, 1) == null,
            "other types ignored");
    }

    private static void skillCastFromProfile() throws Exception {
        VirtualTouchArbiter a = new VirtualTouchArbiter(8);
        JSONObject o = new JSONObject("{\"type\":\"skillcast\",\"x\":0.5,\"y\":0.5,\"maxDrag\":0.25,\"key\":16}");
        SkillCastControl s = SkillCastControl.fromJson(o, a, 800, 400, 0x20000004);
        check(s != null && s.handles(16), "skill key handled");
        s.attach();
        s.setCursor(400f, 100f);
        VirtualTouchArbiter.Frame down = s.keyDown(16, 0L);
        check(down != null && down.actionMasked == VirtualTouchArbiter.ACTION_DOWN
            && down.xs[0] == 400f && down.ys[0] == 200f, "DOWN at skill position");
        List<VirtualTouchArbiter.Frame> t = a.tick(16L);
        check(t.size() == 1 && t.get(0).actionMasked == VirtualTouchArbiter.ACTION_MOVE
            && t.get(0).ys[0] < 200f, "MOVE toward the cursor (up)");
        check(s.keyUp(16, 32L).actionMasked == VirtualTouchArbiter.ACTION_UP, "UP on release");
        s.detach();
    }

    private static void aimReleaseEndsPinch() {
        VirtualTouchArbiter a = new VirtualTouchArbiter(8);
        com.macapk.loader.controls.AimControl aim =
            new com.macapk.loader.controls.AimControl(a, 800f, 400f, 1f);
        int[] phases = new int[3];
        com.macapk.loader.controls.AimControl.PinchSink sink = (ph, x0, y0, x1, y1, now) -> {
            phases[ph]++;
            return new java.util.ArrayList<>();
        };
        aim.setEngaged(true, 0L);
        aim.scroll(1f, 400f, 200f, 1L, sink);
        check(aim.isPinching() && phases[0] == 1, "pinch begun");
        aim.releaseAll(2L);
        check(!aim.isPinching(), "pinch cleared");
        check(phases[2] == 1, "releaseAll ended the pinch through the sink, got " + phases[2]);
        aim.releaseAll(3L);
        check(phases[2] == 1, "second release does not end it again");
        aim.scroll(1f, 400f, 200f, 4L, sink);
        aim.setEngaged(false, 5L);
        check(phases[2] == 2, "disengage mid-scroll ends the pinch");
    }

    private static void aimResetLeavesNoAimOrFire() {
        VirtualTouchArbiter a = new VirtualTouchArbiter(8);
        com.macapk.loader.controls.AimControl aim =
            new com.macapk.loader.controls.AimControl(a, 800f, 400f, 1f);
        aim.setEngaged(true, 0L);
        aim.mouseRel(5f, 5f, 1L);
        check(aim.fire(true, 2L) != null && aim.isAiming(), "aiming and firing");
        aim.releaseAll(3L);
        a.reset();
        check(!aim.isAiming() && !aim.ownsClick(false), "aim state cleared with the arbiter");
        List<VirtualTouchArbiter.Frame> f = aim.mouseRel(5f, 5f, 4L);
        check(f.get(0).actionMasked == VirtualTouchArbiter.ACTION_DOWN,
            "next motion starts with a DOWN, not a bare MOVE");
    }

    public static void main(String[] args) throws Exception {
        aimReleaseEndsPinch();
        aimResetLeavesNoAimOrFire();
        pumpSurvivesThrowingSink();
        teardownLetsPumpIdle();
        joystickFromProfile();
        skillCastFromProfile();
        System.out.println("ControlWiringTest OK");
    }
}
