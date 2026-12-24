// Contract test for VirtualTouchArbiter (AC-21). Plain main, no JUnit.
import com.macapk.loader.VirtualTouchArbiter;
import com.macapk.loader.VirtualTouchArbiter.Frame;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

public class VirtualTouchArbiterContractTest {
    static int checks = 0;
    static int failures = 0;

    static void check(boolean ok, String what) {
        checks++;
        if (!ok) { failures++; System.out.println("FAIL: " + what); }
    }

    static void eq(long expected, long actual, String what) {
        check(expected == actual, what + " expected=" + expected + " actual=" + actual);
    }

    static final int SHIFT = VirtualTouchArbiter.ACTION_POINTER_INDEX_SHIFT;

    static void testOrderingThreeSources() {
        VirtualTouchArbiter a = new VirtualTouchArbiter(10);
        Frame f1 = a.down(11, 1f, 1f, 100);
        check(f1 != null, "first down returns frame");
        eq(VirtualTouchArbiter.ACTION_DOWN, f1.action, "first is ACTION_DOWN");
        eq(1, f1.pointerCount(), "first pointer count");
        Frame f2 = a.down(22, 2f, 2f, 110);
        eq(VirtualTouchArbiter.ACTION_POINTER_DOWN | (1 << SHIFT), f2.action, "second is POINTER_DOWN idx1");
        eq(VirtualTouchArbiter.ACTION_POINTER_DOWN, f2.actionMasked, "second masked");
        eq(1, f2.actionIndex, "second actionIndex");
        eq(2, f2.pointerCount(), "second count");
        Frame f3 = a.down(33, 3f, 3f, 120);
        eq(VirtualTouchArbiter.ACTION_POINTER_DOWN | (2 << SHIFT), f3.action, "third is POINTER_DOWN idx2");
        eq(3, f3.pointerCount(), "third count");
        eq(3, a.activeCount(), "activeCount 3");
        // one downTime across the gesture
        eq(100, f1.downTime, "f1 downTime");
        eq(100, f2.downTime, "f2 downTime");
        eq(100, f3.downTime, "f3 downTime");
        eq(100, a.downTime(), "arbiter downTime");
        // unique pointer ids
        Set<Integer> ids = new HashSet<>();
        for (int id : f3.pointerIds) ids.add(id);
        eq(3, ids.size(), "three unique pointer ids");

        // release middle first
        Frame u2 = a.up(22, 130);
        eq(VirtualTouchArbiter.ACTION_POINTER_UP | (1 << SHIFT), u2.action, "middle release is POINTER_UP idx1");
        eq(VirtualTouchArbiter.ACTION_POINTER_UP, u2.actionMasked, "middle masked");
        eq(1, u2.actionIndex, "middle actionIndex");
        eq(3, u2.pointerCount(), "POINTER_UP frame includes lifted pointer");
        eq(100, u2.downTime, "u2 downTime unchanged");
        eq(2, a.activeCount(), "count after middle release");
        check(!a.isActive(22) && a.isActive(11) && a.isActive(33), "isActive after middle release");

        // release first: remaining {11,33}, 11 at idx0
        Frame u1 = a.up(11, 140);
        eq(VirtualTouchArbiter.ACTION_POINTER_UP | (0 << SHIFT), u1.action, "first release POINTER_UP idx0");
        eq(2, u1.pointerCount(), "u1 count");
        eq(100, u1.downTime, "u1 downTime");

        Frame u3 = a.up(33, 150);
        eq(VirtualTouchArbiter.ACTION_UP, u3.action, "last release is ACTION_UP");
        eq(1, u3.pointerCount(), "UP frame count 1");
        eq(100, u3.downTime, "UP downTime");
        eq(0, a.activeCount(), "empty");
        eq(0, a.downTime(), "downTime cleared when empty");

        // fresh gesture gets a fresh downTime
        Frame n = a.down(44, 0f, 0f, 500);
        eq(VirtualTouchArbiter.ACTION_DOWN, n.action, "new gesture DOWN");
        eq(500, n.downTime, "new gesture fresh downTime");
        eq(500, n.eventTime, "eventTime is now");
    }

    static void testMoveCarriesAllPointers() {
        VirtualTouchArbiter a = new VirtualTouchArbiter(10);
        a.down(1, 10f, 11f, 0);
        a.down(2, 20f, 21f, 1);
        a.down(3, 30f, 31f, 2);
        Frame m = a.move(2, 25f, 26f, 3);
        eq(VirtualTouchArbiter.ACTION_MOVE, m.action, "MOVE action");
        eq(3, m.pointerCount(), "MOVE carries all pointers");
        eq(3, m.xs.length, "xs length");
        eq(3, m.ys.length, "ys length");
        eq(3, m.controlIds.length, "controlIds length");
        for (int i = 0; i < 3; i++) {
            float ex, ey;
            switch (m.controlIds[i]) {
                case 1: ex = 10f; ey = 11f; break;
                case 2: ex = 25f; ey = 26f; break;
                default: ex = 30f; ey = 31f; break;
            }
            check(m.xs[i] == ex && m.ys[i] == ey, "coords for control " + m.controlIds[i]);
        }
        check(a.move(99, 1f, 1f, 4) == null, "move unknown control is null");
        eq(3, a.activeCount(), "move unknown no mutation");
    }

    static void testLowestFreeIdReuseAndStability() {
        VirtualTouchArbiter a = new VirtualTouchArbiter(10);
        a.down(1, 0, 0, 0);
        a.down(2, 0, 0, 1);
        Frame f3 = a.down(3, 0, 0, 2);
        int id1 = idOf(f3, 1), id2 = idOf(f3, 2), id3 = idOf(f3, 3);
        a.up(2, 3);
        Frame m = a.move(3, 1, 1, 4);
        eq(id1, idOf(m, 1), "id of 1 stable after release of 2");
        eq(id3, idOf(m, 3), "id of 3 stable after release of 2");
        Frame f4 = a.down(4, 0, 0, 5);
        eq(id2, idOf(f4, 4), "freed lowest id reused");
        eq(id1, idOf(f4, 1), "id 1 still stable");
        eq(id3, idOf(f4, 3), "id 3 still stable");
    }

    static int idOf(Frame f, int control) {
        for (int i = 0; i < f.controlIds.length; i++) if (f.controlIds[i] == control) return f.pointerIds[i];
        return -1;
    }

    static void testExhaustion() {
        int n = 4;
        VirtualTouchArbiter a = new VirtualTouchArbiter(n);
        Frame last = null;
        for (int i = 0; i < n; i++) {
            last = a.down(100 + i, i, i, i);
            check(last != null, "down " + i + " accepted");
        }
        Set<Integer> ids = new HashSet<>();
        for (int id : last.pointerIds) ids.add(id);
        eq(n, ids.size(), "all ids unique when full");
        check(a.down(999, 0, 0, 50) == null, "down when full returns null");
        eq(n, a.activeCount(), "full refusal no mutation");
        check(!a.isActive(999), "refused control not active");
        Frame freed = a.up(101, 60);
        check(freed != null, "up frees a slot");
        Frame again = a.down(999, 0, 0, 70);
        check(again != null, "down succeeds after free");
        ids.clear();
        for (int id : again.pointerIds) ids.add(id);
        eq(n, ids.size(), "ids unique after refill");
        check(a.down(1000, 0, 0, 80) == null, "full again refuses");
    }

    static void testDuplicateDownRefused() {
        VirtualTouchArbiter a = new VirtualTouchArbiter(5);
        a.down(1, 5f, 6f, 10);
        a.down(2, 7f, 8f, 11);
        check(a.down(2, 100f, 100f, 12) == null, "duplicate down is null");
        eq(2, a.activeCount(), "duplicate no count change");
        eq(10, a.downTime(), "duplicate no downTime change");
        Frame m = a.move(2, 7f, 8f, 13);
        int i2 = m.controlIds[0] == 2 ? 0 : 1;
        check(m.xs[i2] == 7f && m.ys[i2] == 8f, "duplicate did not overwrite coords");
        // duplicate on the very first control too
        check(a.down(1, 0f, 0f, 14) == null, "duplicate first control null");
        eq(10, a.downTime(), "downTime unchanged after first-control duplicate");
    }

    static void testUnknownUpAndReset() {
        VirtualTouchArbiter a = new VirtualTouchArbiter(5);
        check(a.up(7, 1) == null, "up unknown on empty is null");
        a.down(1, 0, 0, 5);
        check(a.up(7, 6) == null, "up unknown is null");
        eq(1, a.activeCount(), "up unknown no mutation");
        a.down(2, 0, 0, 7);
        a.reset();
        eq(0, a.activeCount(), "reset clears count");
        eq(0, a.downTime(), "reset clears downTime");
        check(!a.isActive(1) && !a.isActive(2), "reset clears active");
        Frame f = a.down(1, 0, 0, 900);
        eq(VirtualTouchArbiter.ACTION_DOWN, f.action, "DOWN after reset");
        eq(900, f.downTime, "fresh downTime after reset");
    }

    static void testTickHooks() {
        final VirtualTouchArbiter a = new VirtualTouchArbiter(5);
        final List<String> order = new ArrayList<>();
        VirtualTouchArbiter.TickHook h1 = (arb, now) -> { order.add("h1"); return null; };
        VirtualTouchArbiter.TickHook h2 = (arb, now) -> { order.add("h2"); return arb.down(5, 1, 1, now); };
        VirtualTouchArbiter.TickHook h3 = (arb, now) -> { order.add("h3"); return arb.move(5, 2, 2, now); };
        a.addTickHook(h1);
        a.addTickHook(h2);
        a.addTickHook(h3);
        List<Frame> out = a.tick(10);
        check(order.size() == 3 && order.get(0).equals("h1") && order.get(1).equals("h2")
              && order.get(2).equals("h3"), "hooks run in registration order: " + order);
        eq(2, out.size(), "frames from hooks, null skipped");
        eq(VirtualTouchArbiter.ACTION_DOWN, out.get(0).action, "re-entrant down frame");
        eq(VirtualTouchArbiter.ACTION_MOVE, out.get(1).action, "re-entrant move frame");
        check(a.isActive(5), "hook-made pointer active");

        check(a.removeTickHook(h2), "remove existing hook true");
        check(!a.removeTickHook(h2), "remove again false");
        order.clear();
        a.tick(20);
        check(order.size() == 2 && !order.contains("h2"), "removed hook no longer runs: " + order);

        // deadlock check: tick from one thread, hook re-enters from another thread via join
        final VirtualTouchArbiter b = new VirtualTouchArbiter(3);
        final boolean[] done = new boolean[1];
        b.addTickHook((arb, now) -> {
            Thread t = new Thread(() -> { arb.down(1, 0, 0, now); });
            t.start();
            try { t.join(5000); } catch (InterruptedException e) { }
            done[0] = !t.isAlive();
            return null;
        });
        b.tick(1);
        check(done[0], "hook can use arbiter from another thread without lock held");
    }

    static void testConstants() {
        eq(8, VirtualTouchArbiter.ACTION_POINTER_INDEX_SHIFT, "index shift is 8");
        eq(0, VirtualTouchArbiter.ACTION_DOWN, "MotionEvent.ACTION_DOWN");
        eq(1, VirtualTouchArbiter.ACTION_UP, "MotionEvent.ACTION_UP");
        eq(2, VirtualTouchArbiter.ACTION_MOVE, "MotionEvent.ACTION_MOVE");
        eq(5, VirtualTouchArbiter.ACTION_POINTER_DOWN, "MotionEvent.ACTION_POINTER_DOWN");
        eq(6, VirtualTouchArbiter.ACTION_POINTER_UP, "MotionEvent.ACTION_POINTER_UP");
    }

    public static void main(String[] args) {
        testConstants();
        testOrderingThreeSources();
        testMoveCarriesAllPointers();
        testLowestFreeIdReuseAndStability();
        testExhaustion();
        testDuplicateDownRefused();
        testUnknownUpAndReset();
        testTickHooks();
        if (failures > 0) {
            System.out.println("VirtualTouchArbiterContractTest FAILED (" + failures + " of " + checks + ")");
            System.exit(1);
        }
        System.out.println("VirtualTouchArbiterContractTest OK (" + checks + " checks)");
    }
}
