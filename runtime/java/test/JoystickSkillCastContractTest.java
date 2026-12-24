import com.macapk.loader.VirtualTouchArbiter;
import com.macapk.loader.VirtualTouchArbiter.Frame;
import com.macapk.loader.controls.JoystickControl;
import com.macapk.loader.controls.SkillCastControl;

import org.json.JSONObject;

import java.util.ArrayList;
import java.util.List;

/** Contract test for JoystickControl / SkillCastControl, derived from their public API. */
public class JoystickSkillCastContractTest {
    static int checks = 0;

    static void check(boolean ok, String msg) {
        checks++;
        if (!ok) {
            System.out.println("FAIL: " + msg);
            System.exit(1);
        }
    }

    static boolean near(float a, float b, float tol) { return Math.abs(a - b) <= tol; }

    static final float CX = 500f, CY = 400f, R = 100f;
    static final int K_UP = 1, K_DOWN = 2, K_LEFT = 3, K_RIGHT = 4, K_WALK = 5;

    static JoystickControl joy(VirtualTouchArbiter arb, int id) {
        JoystickControl j = new JoystickControl(arb, id, CX, CY, R,
            K_UP, K_DOWN, K_LEFT, K_RIGHT, K_WALK, 0.5f, 4);
        j.attach();
        return j;
    }

    static long clock = 1000;

    static void settle(VirtualTouchArbiter arb, List<Frame> sink) {
        for (int i = 0; i < 30; i++) sink.addAll(arb.tick(clock += 16));
    }

    static void add(List<Frame> sink, Frame f) { if (f != null) sink.add(f); }

    static void permute(int[] a, int k, List<int[]> out) {
        if (k == a.length) { out.add(a.clone()); return; }
        for (int i = k; i < a.length; i++) {
            int t = a[k]; a[k] = a[i]; a[i] = t;
            permute(a, k + 1, out);
            t = a[k]; a[k] = a[i]; a[i] = t;
        }
    }

    // AC: whatever order keys are pressed/released in, exactly one DOWN, one UP, stable pointer id.
    static void scenarioSingleDownUp() {
        List<int[]> perms = new ArrayList<>();
        permute(new int[] { K_UP, K_DOWN, K_LEFT, K_RIGHT }, 0, perms);
        for (int[] p : perms) {
            for (int rev = 0; rev < 2; rev++) {
                VirtualTouchArbiter arb = new VirtualTouchArbiter(4);
                JoystickControl j = joy(arb, 7);
                List<Frame> frames = new ArrayList<>();
                for (int k : p) { add(frames, j.keyDown(k, clock += 5)); frames.addAll(arb.tick(clock += 5)); }
                settle(arb, frames);
                int upsBeforeLast = 0;
                for (int i = 0; i < p.length; i++) {
                    int k = rev == 0 ? p[i] : p[p.length - 1 - i];
                    Frame f = j.keyUp(k, clock += 5);
                    if (i < p.length - 1 && f != null) upsBeforeLast++;
                    add(frames, f);
                    frames.addAll(arb.tick(clock += 5));
                }
                int downs = 0, ups = 0;
                int pid = -1;
                boolean stable = true;
                for (Frame f : frames) {
                    if (f.actionMasked == VirtualTouchArbiter.ACTION_DOWN) downs++;
                    if (f.actionMasked == VirtualTouchArbiter.ACTION_UP) ups++;
                    if (f.pointerCount() != 1) stable = false;
                    else if (pid < 0) pid = f.pointerIds[0];
                    else if (pid != f.pointerIds[0]) stable = false;
                }
                String tag = java.util.Arrays.toString(p) + " rev=" + rev;
                check(downs == 1, "exactly one DOWN for " + tag + " got " + downs);
                check(ups == 1, "exactly one UP for " + tag + " got " + ups);
                check(upsBeforeLast == 0, "no UP before last release for " + tag);
                check(stable, "stable single pointer id for " + tag);
                check(!arb.isActive(7) && arb.activeCount() == 0, "slot freed after last release " + tag);
            }
        }
    }

    // AC: diagonals normalised to the same radius as cardinals once settled.
    static void scenarioDiagonalMagnitude() {
        VirtualTouchArbiter a1 = new VirtualTouchArbiter(2);
        JoystickControl card = joy(a1, 1);
        card.keyDown(K_RIGHT, clock += 5);
        settle(a1, new ArrayList<Frame>());
        float cardMag = (float) Math.hypot(card.x() - CX, card.y() - CY);

        VirtualTouchArbiter a2 = new VirtualTouchArbiter(2);
        JoystickControl diag = joy(a2, 1);
        diag.keyDown(K_UP, clock += 5);
        diag.keyDown(K_RIGHT, clock += 5);
        settle(a2, new ArrayList<Frame>());
        float diagMag = (float) Math.hypot(diag.x() - CX, diag.y() - CY);

        check(near(cardMag, R, 0.5f), "cardinal magnitude equals radius, got " + cardMag);
        check(near(diagMag, cardMag, 0.5f), "diagonal magnitude equals cardinal: " + diagMag + " vs " + cardMag);
        check(diag.x() > CX && diag.y() < CY, "up+right points up-right (screen y grows down)");
    }

    // AC: opposing keys cancel to centre without lifting the pointer.
    static void scenarioOpposingKeysCentre() {
        VirtualTouchArbiter arb = new VirtualTouchArbiter(2);
        JoystickControl j = joy(arb, 3);
        List<Frame> frames = new ArrayList<>();
        add(frames, j.keyDown(K_LEFT, clock += 5));
        settle(arb, frames);
        check(near(j.x(), CX - R, 0.5f), "left alone settles at centre-radius");
        add(frames, j.keyDown(K_RIGHT, clock += 5));
        settle(arb, frames);
        check(near(j.x(), CX, 0.5f) && near(j.y(), CY, 0.5f), "left+right settles at centre");
        check(j.isActive() && arb.isActive(3), "pointer still held while opposing keys down");
        int ups = 0;
        for (Frame f : frames) if (f.actionMasked == VirtualTouchArbiter.ACTION_UP) ups++;
        check(ups == 0, "no UP emitted by opposing keys");
    }

    // AC: skill-cast DOWN at skill, MOVE clamped to max drag, UP on key up.
    static void scenarioSkillCast() {
        VirtualTouchArbiter arb = new VirtualTouchArbiter(2);
        SkillCastControl s = new SkillCastControl(arb, 9, 200f, 300f, 50f, 20);
        s.attach();
        check(s.handles(20) && !s.handles(21), "handles only its key");
        Frame d = s.keyDown(20, clock += 5);
        check(d != null && d.actionMasked == VirtualTouchArbiter.ACTION_DOWN, "key down gives DOWN");
        check(near(d.xs[0], 200f, 0.01f) && near(d.ys[0], 300f, 0.01f), "DOWN at skill position");
        s.setCursor(1000f, 300f);
        List<Frame> moves = arb.tick(clock += 16);
        check(moves.size() == 1 && moves.get(0).actionMasked == VirtualTouchArbiter.ACTION_MOVE, "tick gives one MOVE");
        check(near(moves.get(0).xs[0], 250f, 0.01f) && near(moves.get(0).ys[0], 300f, 0.01f),
            "far cursor clamped to maxDrag from skill");
        s.setCursor(220f, 300f);
        moves = arb.tick(clock += 16);
        check(moves.size() == 1 && near(moves.get(0).xs[0], 220f, 0.01f), "near cursor not clamped");
        Frame u = s.keyUp(20, clock += 5);
        check(u != null && u.actionMasked == VirtualTouchArbiter.ACTION_UP, "key up gives UP");
        check(!arb.isActive(9), "slot freed after UP");
    }

    // AC: JSON round-trip for both types; concurrent controls get distinct pointer ids.
    static void scenarioJsonAndConcurrent() throws Exception {
        VirtualTouchArbiter arb = new VirtualTouchArbiter(4);
        JoystickControl j = new JoystickControl(arb, 11, CX, CY, R,
            K_UP, K_DOWN, K_LEFT, K_RIGHT, K_WALK, 0.5f, 4);
        SkillCastControl s = new SkillCastControl(arb, 12, 200f, 300f, 50f, 20);
        JSONObject jj = j.toJson();
        JSONObject sj = s.toJson();
        check("joystick".equals(jj.getString("type")), "joystick type tag");
        check("skillcast".equals(sj.getString("type")), "skillcast type tag");
        JoystickControl j2 = JoystickControl.fromJson(jj, arb);
        SkillCastControl s2 = SkillCastControl.fromJson(sj, arb);
        check(j2 != null && s2 != null, "fromJson restores both");
        check(j2.toJson().toString().equals(jj.toString()), "joystick JSON round-trips");
        check(s2.toJson().toString().equals(sj.toString()), "skillcast JSON round-trips");
        check(j2.controlId() == 11 && s2.controlId() == 12, "ids preserved");
        check(JoystickControl.fromJson(sj, arb) == null && SkillCastControl.fromJson(jj, arb) == null,
            "wrong type yields null");

        Frame d1 = j2.keyDown(K_RIGHT, clock += 5);
        Frame d2 = s2.keyDown(20, clock += 5);
        check(d1 != null && d1.actionMasked == VirtualTouchArbiter.ACTION_DOWN, "first control DOWN");
        check(d2 != null && d2.actionMasked == VirtualTouchArbiter.ACTION_POINTER_DOWN, "second control POINTER_DOWN");
        check(d2.pointerCount() == 2 && d2.pointerIds[0] != d2.pointerIds[1], "distinct pointer ids");
        check(arb.activeCount() == 2, "both held together");
    }

    public static void main(String[] args) throws Exception {
        scenarioSingleDownUp();
        scenarioDiagonalMagnitude();
        scenarioOpposingKeysCentre();
        scenarioSkillCast();
        scenarioJsonAndConcurrent();
        System.out.println("JoystickSkillCastContractTest OK (" + checks + " checks)");
    }
}
