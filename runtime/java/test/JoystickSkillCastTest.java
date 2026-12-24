import com.macapk.loader.VirtualTouchArbiter;
import com.macapk.loader.VirtualTouchArbiter.Frame;
import com.macapk.loader.controls.JoystickControl;
import com.macapk.loader.controls.SkillCastControl;

import java.util.ArrayList;
import java.util.List;

/** Host gate for P3-CONTROLS-JOY. Plain main; nonzero exit on failure. */
public class JoystickSkillCastTest {
    static int failures;
    static int checks;

    static final int W = 51, S = 47, A = 29, D = 32, SHIFT = 59, Q = 45;
    static final int[] KEYS = { W, S, A, D };
    static final float CX = 300f, CY = 700f, R = 100f;
    static final float[] DX = { 0, 0, -1, 1 }, DY = { -1, 1, 0, 0 };

    static void check(boolean ok, String what) {
        checks++;
        if (!ok) { failures++; if (failures < 30) System.err.println("FAIL: " + what); }
    }

    static boolean near(float a, float b) { return Math.abs(a - b) < 0.01f; }

    static void settle(VirtualTouchArbiter arb, long[] clock, List<Frame> out) {
        for (int i = 0; i < 12; i++) out.addAll(arb.tick(clock[0] += 16));
    }

    static float[] expected(boolean[] held, boolean walk, float walkScale) {
        float dx = 0, dy = 0;
        for (int i = 0; i < 4; i++) if (held[i]) { dx += DX[i]; dy += DY[i]; }
        float len = (float) Math.sqrt(dx * dx + dy * dy);
        if (len < 1e-6f) return new float[] { CX, CY };
        float r = walk ? R * walkScale : R;
        return new float[] { CX + dx / len * r, CY + dy / len * r };
    }

    static void permute(int[] a, int k, List<int[]> out) {
        if (k == a.length) { out.add(a.clone()); return; }
        for (int i = k; i < a.length; i++) {
            int t = a[k]; a[k] = a[i]; a[i] = t;
            permute(a, k + 1, out);
            t = a[k]; a[k] = a[i]; a[i] = t;
        }
    }

    static void checkVector(VirtualTouchArbiter arb, JoystickControl js, boolean[] held,
                            boolean walk, String ctx) {
        float[] e = expected(held, walk, 0.5f);
        check(arb.activeCount() == 1, ctx + ": one pointer, got " + arb.activeCount());
        check(arb.isActive(7), ctx + ": control 7 holds the slot");
        check(near(js.x(), e[0]) && near(js.y(), e[1]),
            ctx + ": vector (" + js.x() + "," + js.y() + ") != (" + e[0] + "," + e[1] + ")");
    }

    static void joystickOrders() {
        List<int[]> perms = new ArrayList<>();
        permute(new int[] { 0, 1, 2, 3 }, 0, perms);
        for (int[] press : perms) {
            for (int[] release : perms) {
                VirtualTouchArbiter arb = new VirtualTouchArbiter(4);
                JoystickControl js = new JoystickControl(arb, 7, CX, CY, R, W, S, A, D, SHIFT, 0.5f, 4);
                js.attach();
                long[] clock = { 1000 };
                List<Frame> frames = new ArrayList<>();
                boolean[] held = new boolean[4];
                String ctx = "press" + java.util.Arrays.toString(press)
                    + " release" + java.util.Arrays.toString(release);
                int downs = 0;
                for (int k : press) {
                    Frame f = js.keyDown(KEYS[k], clock[0] += 5);
                    held[k] = true;
                    if (f != null) { downs++; check(f.actionMasked == VirtualTouchArbiter.ACTION_DOWN, ctx + ": first is DOWN"); }
                    settle(arb, clock, frames);
                    checkVector(arb, js, held, false, ctx + " press " + k);
                }
                check(downs == 1, ctx + ": exactly one DOWN, got " + downs);
                for (int i = 0; i < release.length; i++) {
                    int k = release[i];
                    Frame f = js.keyUp(KEYS[k], clock[0] += 5);
                    held[k] = false;
                    if (i < release.length - 1) {
                        check(f == null, ctx + ": no UP before the last key");
                        settle(arb, clock, frames);
                        checkVector(arb, js, held, false, ctx + " release " + k);
                    } else {
                        check(f != null && f.actionMasked == VirtualTouchArbiter.ACTION_UP,
                            ctx + ": last release is UP");
                        check(arb.activeCount() == 0, ctx + ": slot freed");
                    }
                }
                for (Frame f : frames) {
                    check(f.pointerIds.length == 1 && f.pointerIds[0] == 0, ctx + ": single pointer id 0 in MOVEs");
                    check(f.actionMasked == VirtualTouchArbiter.ACTION_MOVE, ctx + ": ticks emit MOVE");
                    float dx = f.xs[0] - CX, dy = f.ys[0] - CY;
                    check(Math.sqrt(dx * dx + dy * dy) <= R + 0.01f, ctx + ": stays inside radius");
                }
            }
        }
    }

    static void walkAndSmoothing() {
        VirtualTouchArbiter arb = new VirtualTouchArbiter(4);
        JoystickControl js = new JoystickControl(arb, 7, CX, CY, R, W, S, A, D, SHIFT, 0.5f, 4);
        js.attach();
        long[] clock = { 0 };
        Frame down = js.keyDown(D, clock[0] += 5);
        check(down != null && near(down.xs[0], CX) && near(down.ys[0], CY), "DOWN at centre");
        Frame m1 = arb.tick(clock[0] += 16).get(0);
        check(near(m1.xs[0], CX + R / 4) && near(m1.ys[0], CY), "first tick moves radius/smoothTicks, got " + m1.xs[0]);
        for (int i = 0; i < 4; i++) arb.tick(clock[0] += 16);
        check(near(js.x(), CX + R), "full radius reached");
        check(arb.tick(clock[0] += 16).isEmpty(), "settled: no further MOVE");

        check(js.keyDown(SHIFT, clock[0] += 5) == null, "walk key emits nothing itself");
        for (int i = 0; i < 6; i++) arb.tick(clock[0] += 16);
        check(near(js.x(), CX + R * 0.5f) && near(js.y(), CY), "walk halves the radius, got " + js.x());
        check(arb.activeCount() == 1, "walk keeps one pointer");
        js.keyUp(SHIFT, clock[0] += 5);
        for (int i = 0; i < 6; i++) arb.tick(clock[0] += 16);
        check(near(js.x(), CX + R), "walk release restores radius");

        check(js.keyDown(D, clock[0] += 5) == null && arb.activeCount() == 1, "auto-repeat ignored");
        Frame up = js.keyUp(D, clock[0] += 5);
        check(up != null && up.actionMasked == VirtualTouchArbiter.ACTION_UP, "UP on last key");
        check(js.keyUp(D, clock[0] += 5) == null, "stray key up ignored");
        check(arb.tick(clock[0] += 16).isEmpty(), "no MOVE once idle");

        js.keyDown(W, clock[0] += 5);
        js.keyDown(S, clock[0] += 5);
        for (int i = 0; i < 6; i++) arb.tick(clock[0] += 16);
        check(arb.activeCount() == 1 && near(js.x(), CX) && near(js.y(), CY), "opposing keys cancel at centre, pointer kept");
        check(js.releaseAll(clock[0] += 5) != null && arb.activeCount() == 0, "releaseAll lifts");
    }

    static void joystickJson() throws Exception {
        VirtualTouchArbiter arb = new VirtualTouchArbiter(4);
        JoystickControl js = new JoystickControl(arb, 7, CX, CY, R, W, S, A, D, SHIFT, 0.5f, 4);
        JoystickControl back = JoystickControl.fromJson(js.toJson(), arb);
        check(back != null && back.toJson().toString().equals(js.toJson().toString()), "joystick json round trip");
        check(JoystickControl.fromJson(new org.json.JSONObject().put("type", "skillcast"), arb) == null, "other type -> null");
        check(JoystickControl.fromJson(null, arb) == null, "null -> null");
        boolean threw = false;
        try { JoystickControl.fromJson(new org.json.JSONObject().put("type", "joystick"), arb); }
        catch (IllegalArgumentException e) { threw = true; }
        check(threw, "zero radius rejected");
    }

    static void skillCast() throws Exception {
        VirtualTouchArbiter arb = new VirtualTouchArbiter(4);
        SkillCastControl sc = new SkillCastControl(arb, 9, 900f, 500f, 120f, Q);
        sc.attach();
        long[] clock = { 0 };
        check(sc.keyDown(W, 1) == null, "other key ignored");
        Frame d = sc.keyDown(Q, clock[0] += 5);
        check(d != null && d.actionMasked == VirtualTouchArbiter.ACTION_DOWN
            && near(d.xs[0], 900f) && near(d.ys[0], 500f), "DOWN at the skill");
        check(sc.keyDown(Q, clock[0] += 5) == null, "auto-repeat ignored");
        check(arb.tick(clock[0] += 16).isEmpty(), "no cursor yet: no MOVE");

        sc.setCursor(960f, 500f);
        List<Frame> t = arb.tick(clock[0] += 16);
        check(t.size() == 1 && t.get(0).actionMasked == VirtualTouchArbiter.ACTION_MOVE
            && near(t.get(0).xs[0], 960f) && near(t.get(0).ys[0], 500f), "MOVE toward cursor");
        check(arb.tick(clock[0] += 16).isEmpty(), "cursor unchanged: no MOVE");

        sc.setCursor(900f, 100f);
        t = arb.tick(clock[0] += 16);
        check(t.size() == 1 && near(t.get(0).xs[0], 900f) && near(t.get(0).ys[0], 380f),
            "drag clamped to maxDrag, got " + t.get(0).ys[0]);

        Frame u = sc.keyUp(Q, clock[0] += 5);
        check(u != null && u.actionMasked == VirtualTouchArbiter.ACTION_UP && near(u.ys[0], 380f), "UP on key up");
        check(arb.activeCount() == 0 && sc.keyUp(Q, clock[0] += 5) == null, "released; stray up ignored");

        SkillCastControl back = SkillCastControl.fromJson(sc.toJson(), arb);
        check(back != null && back.toJson().toString().equals(sc.toJson().toString()), "skillcast json round trip");
        check(SkillCastControl.fromJson(new org.json.JSONObject().put("type", "joystick"), arb) == null, "other type -> null");
    }

    static void coexist() {
        VirtualTouchArbiter arb = new VirtualTouchArbiter(4);
        JoystickControl js = new JoystickControl(arb, 7, CX, CY, R, W, S, A, D, SHIFT, 0.5f, 4);
        SkillCastControl sc = new SkillCastControl(arb, 9, 900f, 500f, 120f, Q);
        js.attach(); sc.attach();
        js.keyDown(W, 1);
        Frame d = sc.keyDown(Q, 2);
        check(d != null && d.actionMasked == VirtualTouchArbiter.ACTION_POINTER_DOWN && d.pointerCount() == 2,
            "skill-cast is a second pointer beside the joystick");
        check(d.pointerIds[0] != d.pointerIds[1], "distinct pointer ids");
        sc.keyUp(Q, 3);
        check(arb.activeCount() == 1 && arb.isActive(7), "joystick pointer survives the cast");
    }

    public static void main(String[] args) throws Exception {
        joystickOrders();
        walkAndSmoothing();
        joystickJson();
        skillCast();
        coexist();
        System.out.println("checks=" + checks + " failures=" + failures);
        if (failures != 0) System.exit(1);
    }
}
