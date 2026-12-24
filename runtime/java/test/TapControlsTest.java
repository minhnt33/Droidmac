import com.macapk.loader.VirtualTouchArbiter;
import com.macapk.loader.VirtualTouchArbiter.Frame;
import com.macapk.loader.controls.TapControls;

import org.json.JSONObject;

import java.util.ArrayList;
import java.util.List;

/** Host gate for P3-CONTROLS-BASIC. Plain main; nonzero exit on failure. */
public class TapControlsTest {
    static int failures;
    static int checks;

    static final int KEY = 40, TICK_MS = 4;

    static void check(boolean ok, String what) {
        checks++;
        if (!ok) { failures++; System.err.println("FAIL: " + what); }
    }

    static String act(Frame f) {
        String t = VirtualTouchArbiter.formatTrace(f);
        int i = t.indexOf("act=") + 4;
        return t.substring(i, t.indexOf('(', i));
    }

    static int count(List<Frame> fs, String name) {
        int n = 0;
        for (Frame f : fs) if (act(f).equals(name)) n++;
        return n;
    }

    static void add(List<Frame> out, Frame f) { if (f != null) out.add(f); }

    static List<Frame> run(TapControls c, VirtualTouchArbiter arb, long from, long to) {
        List<Frame> out = new ArrayList<>();
        for (long t = from; t <= to; t += TICK_MS) out.addAll(arb.tick(t));
        return out;
    }

    static void turbo(float hz) {
        VirtualTouchArbiter arb = new VirtualTouchArbiter(4);
        TapControls c = TapControls.turbo(arb, 1, KEY, 100, 200, hz, 20);
        c.attach();
        List<Frame> out = new ArrayList<>();
        add(out, c.keyDown(KEY, 0));
        for (long t = 1; t <= 1000; t += 1) {
            if (t % 3 == 0) add(out, c.keyDown(KEY, t));
            if (t % TICK_MS == 0) out.addAll(arb.tick(t));
        }
        add(out, c.keyUp(KEY, 1001));
        int downs = count(out, "DOWN");
        check(Math.abs(downs - hz) <= 1, "turbo " + hz + "Hz gave " + downs + " taps in 1s");
        check(downs == count(out, "UP"), "turbo " + hz + "Hz every DOWN has an UP");
        check(arb.activeCount() == 0, "turbo " + hz + "Hz leaves nothing held");
    }

    static void holdDedupesOsRepeat() {
        VirtualTouchArbiter arb = new VirtualTouchArbiter(4);
        TapControls c = TapControls.hold(arb, 2, KEY, 50, 60);
        c.attach();
        List<Frame> out = new ArrayList<>();
        add(out, c.keyDown(KEY, 0));
        for (long t = 30; t < 600; t += 30) { add(out, c.keyDown(KEY, t)); out.addAll(arb.tick(t)); }
        check(count(out, "DOWN") == 1 && out.size() == 1, "hold with OS repeat gives one DOWN and nothing else");
        add(out, c.keyUp(KEY, 700));
        check(count(out, "UP") == 1 && out.size() == 2, "hold releases with exactly one UP");
        check(c.keyUp(KEY, 710) == null, "second keyUp is a no-op");
        check(c.keyDown(99, 720) == null, "foreign key ignored");
    }

    static void tapDedupesAndReleases() {
        VirtualTouchArbiter arb = new VirtualTouchArbiter(4);
        TapControls c = TapControls.tap(arb, 3, KEY, 10, 20, 40);
        c.attach();
        List<Frame> out = new ArrayList<>();
        add(out, c.keyDown(KEY, 0));
        add(out, c.keyDown(KEY, 10));
        out.addAll(run(c, arb, 0, 200));
        check(count(out, "DOWN") == 1 && count(out, "UP") == 1, "tap with repeat is one DOWN, one UP");
        add(out, c.keyUp(KEY, 300));
        add(out, c.keyDown(KEY, 400));
        out.addAll(run(c, arb, 400, 600));
        check(count(out, "DOWN") == 2 && count(out, "UP") == 2, "a fresh press taps again");
    }

    static void swipeShape() {
        for (TapControls.Direction d : TapControls.Direction.values()) {
            VirtualTouchArbiter arb = new VirtualTouchArbiter(4);
            TapControls c = TapControls.swipe(arb, 4, KEY, 100, 100, d, 80, 4);
            c.attach();
            List<Frame> out = new ArrayList<>();
            add(out, c.keyDown(KEY, 0));
            add(out, c.keyDown(KEY, 5));
            out.addAll(run(c, arb, 0, 200));
            check(out.size() == 6, d + " swipe emits DOWN, MOVE x4, UP (got " + out.size() + ")");
            check(act(out.get(0)).equals("DOWN") && act(out.get(out.size() - 1)).equals("UP"), d + " swipe ends DOWN..UP");
            check(count(out, "MOVE") == 4, d + " swipe MOVE count");
            Frame last = out.get(out.size() - 1);
            float ex = 100 + (d == TapControls.Direction.RIGHT ? 80 : d == TapControls.Direction.LEFT ? -80 : 0);
            float ey = 100 + (d == TapControls.Direction.DOWN ? 80 : d == TapControls.Direction.UP ? -80 : 0);
            check(Math.abs(last.xs[0] - ex) < 0.01f && Math.abs(last.ys[0] - ey) < 0.01f, d + " swipe travels the length");
        }
    }

    static void jsonAndErrors() throws Exception {
        VirtualTouchArbiter arb = new VirtualTouchArbiter(4);
        TapControls t = TapControls.fromJson(new JSONObject(
            "{\"type\":\"turbo\",\"id\":5,\"key\":40,\"x\":0.5,\"y\":0.25,\"hz\":10}"), arb, 1000, 800, 7);
        check(t != null && t.kind() == TapControls.Kind.TURBO && t.controlId() == 7 && t.handles(40), "turbo fromJson");
        JSONObject back = t.toJson();
        check(back.getDouble("x") == 500.0 && back.getDouble("hz") == 10.0, "toJson carries scaled x and hz");
        TapControls s = TapControls.fromJson(new JSONObject(
            "{\"type\":\"swipe\",\"key\":1,\"x\":0,\"y\":0,\"direction\":\"up\",\"length\":0.5}"), arb, 1000, 800, 8);
        check(s != null && s.toJson().getDouble("length") == 400.0, "swipe length scales by shorter side");
        check(TapControls.fromJson(new JSONObject("{\"type\":\"joystick\"}"), arb) == null, "other types are null");
        check(TapControls.fromJson(null, arb) == null, "null json is null");
        boolean threw = false;
        try { TapControls.fromJson(new JSONObject("{\"type\":\"turbo\",\"key\":1,\"hz\":0}"), arb); }
        catch (IllegalArgumentException e) { threw = true; }
        check(threw, "turbo hz 0 rejected");
        threw = false;
        try { TapControls.fromJson(new JSONObject("{\"type\":\"swipe\",\"key\":1,\"length\":5}"), arb); }
        catch (IllegalArgumentException e) { threw = true; }
        check(threw, "swipe without direction rejected");
    }

    static void releaseAllAndFull() {
        VirtualTouchArbiter arb = new VirtualTouchArbiter(1);
        TapControls a = TapControls.hold(arb, 1, 10, 0, 0);
        TapControls b = TapControls.hold(arb, 2, 11, 0, 0);
        check(a.keyDown(10, 0) != null, "first hold downs");
        check(b.keyDown(11, 1) == null, "full arbiter yields null");
        check(a.releaseAll(2) != null && arb.activeCount() == 0, "releaseAll lifts the pointer");
        check(a.releaseAll(3) == null, "releaseAll idempotent");
        check(a.keyDown(10, 4) != null, "key usable after releaseAll");
    }

    /** Virtual-time scheduler: runs posted tasks in due order up to a horizon. */
    static final class FakeLoop implements com.macapk.loader.ArbiterTickPump.Scheduler {
        final java.util.PriorityQueue<long[]> due = new java.util.PriorityQueue<>((p, q) -> Long.compare(p[0], q[0]));
        final List<Runnable> tasks = new ArrayList<>();
        long now;
        public void postDelayed(Runnable r, long delayMs) {
            tasks.add(r);
            due.add(new long[] { now + delayMs, tasks.size() - 1 });
        }
        void runUntil(long t) {
            while (!due.isEmpty() && due.peek()[0] <= t) {
                long[] e = due.poll();
                now = e[0];
                tasks.get((int) e[1]).run();
            }
            now = t;
        }
    }

    static void pumpLifecycle() {
        VirtualTouchArbiter arb = new VirtualTouchArbiter(4);
        FakeLoop loop = new FakeLoop();
        List<Frame> out = new ArrayList<>();
        TapControls turbo = TapControls.turbo(arb, 1, KEY, 10, 10, 10, 20);
        turbo.attach();
        TapControls hold = TapControls.hold(arb, 2, KEY + 1, 20, 20);
        com.macapk.loader.ArbiterTickPump pump = new com.macapk.loader.ArbiterTickPump(loop,
            () -> arb.activeCount() > 0 || turbo.isKeyHeld(),
            now -> out.addAll(arb.tick(now)), () -> loop.now);

        check(!pump.isRunning() && loop.due.isEmpty(), "pump idle before any down");
        loop.runUntil(500);
        check(out.isEmpty(), "idle pump ticks nothing");

        Frame f = hold.keyDown(KEY + 1, loop.now);
        pump.ensureRunning();
        pump.ensureRunning();
        check(pump.isRunning() && loop.due.size() == 1, "first down starts exactly one loop");
        loop.runUntil(loop.now + 200);
        check(pump.isRunning(), "pump keeps running while a pointer is held");
        check(hold.keyUp(KEY + 1, loop.now) != null, "hold UP");
        loop.runUntil(loop.now + 100);
        check(!pump.isRunning() && loop.due.isEmpty(), "pump stops after last UP with no tick-driven work");

        long start = loop.now;
        List<Frame> taps = new ArrayList<>();
        add(taps, turbo.keyDown(KEY, start));
        pump.ensureRunning();
        out.clear();
        loop.runUntil(start + 1000);
        taps.addAll(out);
        int downs = count(taps, "DOWN");
        check(Math.abs(downs - 10) <= 1, "turbo driven only by the pump gave " + downs + " taps in 1s");
        check(pump.isRunning(), "pump keeps running while the turbo key is held, even between taps");
        add(taps, turbo.keyUp(KEY, loop.now));
        loop.runUntil(loop.now + 100);
        check(!pump.isRunning() && arb.activeCount() == 0, "pump stops after turbo release");
        long later = loop.now;
        pump.ensureRunning();
        check(pump.isRunning() && !loop.due.isEmpty() && f != null && later == loop.now, "pump restarts on the next down");
    }

    public static void main(String[] args) throws Exception {
        pumpLifecycle();
        turbo(5); turbo(10); turbo(20);
        holdDedupesOsRepeat();
        tapDedupesAndReleases();
        swipeShape();
        jsonAndErrors();
        releaseAllAndFull();
        System.out.println("TapControlsTest checks=" + checks + " failures=" + failures);
        if (failures != 0) System.exit(1);
    }
}
