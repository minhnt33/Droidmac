// Host-JVM test for VirtualTouchArbiter (plain main(), no JUnit).
// runtime/scripts/build.sh excludes runtime/java/test/ from the runtime build.
//   javac -d /tmp/vta runtime/java/com/macapk/loader/VirtualTouchArbiter.java runtime/java/test/VirtualTouchArbiterTest.java
//   java -cp /tmp/vta VirtualTouchArbiterTest
import com.macapk.loader.VirtualTouchArbiter;
import com.macapk.loader.VirtualTouchArbiter.Frame;

import java.util.HashSet;
import java.util.List;
import java.util.Set;

public final class VirtualTouchArbiterTest {

    private static final int KEY_A = 29, PAD_STICK = 1000, MACRO = 2000;
    private static int checks = 0;

    private static void check(boolean ok, String what) {
        checks++;
        if (!ok) throw new AssertionError(what);
    }

    private static void orderingOverThreeSources() {
        VirtualTouchArbiter a = new VirtualTouchArbiter(8);
        Frame d1 = a.down(KEY_A, 10f, 10f, 100L);
        Frame d2 = a.down(PAD_STICK, 20f, 20f, 110L);
        Frame d3 = a.down(MACRO, 30f, 30f, 120L);
        check(d1.actionMasked == VirtualTouchArbiter.ACTION_DOWN, "first pointer is DOWN");
        check(d2.actionMasked == VirtualTouchArbiter.ACTION_POINTER_DOWN && d2.actionIndex == 1, "second is POINTER_DOWN idx 1");
        check(d3.actionMasked == VirtualTouchArbiter.ACTION_POINTER_DOWN && d3.actionIndex == 2, "third is POINTER_DOWN idx 2");
        check(d3.action == (VirtualTouchArbiter.ACTION_POINTER_DOWN | (2 << VirtualTouchArbiter.ACTION_POINTER_INDEX_SHIFT)), "index packed");
        check(d1.downTime == 100L && d2.downTime == 100L && d3.downTime == 100L, "one downTime for the whole gesture");
        check(d3.pointerCount() == 3, "third event carries 3 pointers");

        Frame u2 = a.up(PAD_STICK, 130L);
        check(u2.actionMasked == VirtualTouchArbiter.ACTION_POINTER_UP && u2.actionIndex == 1, "middle release is POINTER_UP idx 1");
        check(u2.pointerCount() == 3 && u2.controlIds[1] == PAD_STICK, "POINTER_UP still describes the lifted pointer");
        check(a.activeCount() == 2, "two remain");
        Frame u1 = a.up(KEY_A, 140L);
        check(u1.actionMasked == VirtualTouchArbiter.ACTION_POINTER_UP && u1.actionIndex == 0, "still POINTER_UP while another is held");
        Frame u3 = a.up(MACRO, 150L);
        check(u3.actionMasked == VirtualTouchArbiter.ACTION_UP && u3.pointerCount() == 1, "last release is UP");
        check(u3.downTime == 100L, "UP keeps the gesture downTime");
        check(a.activeCount() == 0 && a.downTime() == 0L, "gesture closed");

        Frame again = a.down(KEY_A, 1f, 1f, 500L);
        check(again.actionMasked == VirtualTouchArbiter.ACTION_DOWN && again.downTime == 500L, "next gesture gets a fresh DOWN and downTime");
    }

    private static void pointerIdsStayStable() {
        VirtualTouchArbiter a = new VirtualTouchArbiter(8);
        a.down(1, 0f, 0f, 1L);
        Frame d2 = a.down(2, 0f, 0f, 2L);
        int idOf2 = d2.pointerIds[1];
        a.up(1, 3L);
        Frame m = a.move(2, 5f, 5f, 4L);
        check(m.pointerIds[0] == idOf2, "releasing pointer 1 must not renumber pointer 2");
        Frame d3 = a.down(3, 0f, 0f, 5L);
        check(d3.pointerIds[0] != d3.pointerIds[1], "freed id is reused without colliding");
    }

    private static void moveCarriesEveryPointer() {
        VirtualTouchArbiter a = new VirtualTouchArbiter(8);
        a.down(KEY_A, 1f, 1f, 1L);
        a.down(PAD_STICK, 2f, 2f, 2L);
        a.down(MACRO, 3f, 3f, 3L);
        Frame m = a.move(PAD_STICK, 9f, 8f, 4L);
        check(m.actionMasked == VirtualTouchArbiter.ACTION_MOVE && m.action == VirtualTouchArbiter.ACTION_MOVE, "MOVE has no index packed");
        check(m.pointerCount() == 3, "MOVE carries all 3 pointers");
        check(m.xs[0] == 1f && m.xs[1] == 9f && m.ys[1] == 8f && m.xs[2] == 3f, "only the moved pointer changed");
        check(a.move(12345, 0f, 0f, 5L) == null, "move of unknown control is refused");
        check(a.up(12345, 5L) == null, "up of unknown control is refused");
    }

    private static void exhaustionRefusedWithUniqueIds() {
        VirtualTouchArbiter a = new VirtualTouchArbiter(3);
        Set<Integer> ids = new HashSet<>();
        for (int c = 0; c < 3; c++) {
            Frame f = a.down(c, c, c, 10L + c);
            check(f != null, "slot " + c + " granted");
            ids.add(f.pointerIds[f.actionIndex]);
        }
        check(ids.size() == 3, "ids unique: " + ids);
        check(a.down(99, 0f, 0f, 20L) == null, "fourth control refused when exhausted");
        check(a.activeCount() == 3 && !a.isActive(99), "refusal changed nothing");
        check(a.down(1, 0f, 0f, 21L) == null, "duplicate control refused");
        a.up(1, 22L);
        Frame reuse = a.down(99, 0f, 0f, 23L);
        check(reuse != null && reuse.pointerCount() == 3, "freed slot is reusable");
        Set<Integer> after = new HashSet<>();
        for (int id : reuse.pointerIds) after.add(id);
        check(after.size() == 3, "ids still unique after reuse: " + after);
    }

    private static void tickHooksRun() {
        VirtualTouchArbiter a = new VirtualTouchArbiter(4);
        a.down(KEY_A, 0f, 0f, 1L);
        VirtualTouchArbiter.TickHook drift = (arb, now) -> arb.move(KEY_A, now, 0f, now);
        VirtualTouchArbiter.TickHook idle = (arb, now) -> null;
        a.addTickHook(drift);
        a.addTickHook(idle);
        List<Frame> out = a.tick(16L);
        check(out.size() == 1 && out.get(0).xs[0] == 16f, "tick returns only produced frames");
        check(a.removeTickHook(drift) && a.tick(32L).isEmpty(), "removed hook no longer runs");
    }

    public static void main(String[] args) {
        orderingOverThreeSources();
        pointerIdsStayStable();
        moveCarriesEveryPointer();
        exhaustionRefusedWithUniqueIds();
        tickHooksRun();
        System.out.println("VirtualTouchArbiterTest OK (" + checks + " checks)");
    }
}
