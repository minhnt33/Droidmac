import com.macapk.loader.ArbiterTickPump;
import com.macapk.loader.VirtualTouchArbiter;
import com.macapk.loader.VirtualTouchArbiter.Frame;
import com.macapk.loader.controls.TapControls;

import java.util.ArrayList;
import java.util.List;

/** Contract test for AC-23 basic controls (tap/hold/turbo/swipe) and the tick pump. */
public class TapControlsContractTest {
    static int checks = 0;

    static void check(boolean ok, String msg) {
        checks++;
        if (!ok) {
            System.out.println("FAIL: " + msg);
            System.exit(1);
        }
    }

    static void add(List<Frame> out, Frame f) { if (f != null) out.add(f); }

    static int count(List<Frame> fs, int action) {
        int n = 0;
        for (Frame f : fs) if (f.actionMasked == action) n++;
        return n;
    }

    // AC-23: turbo at R Hz yields R*T/1000 +-1 taps; OS key repeat does not add taps.
    static void turbo(float hz, int durMs) {
        VirtualTouchArbiter a = new VirtualTouchArbiter(4);
        TapControls c = TapControls.turbo(a, 1, 29, 10f, 20f, hz, 20L);
        c.attach();
        List<Frame> fs = new ArrayList<>();
        add(fs, c.keyDown(29, 0L));
        for (long t = 1; t <= durMs; t++) {
            if (t % 7 == 0) add(fs, c.keyDown(29, t)); // OS autorepeat noise
            fs.addAll(a.tick(t));
        }
        add(fs, c.keyUp(29, durMs));
        fs.addAll(a.tick(durMs + 1));
        int expected = Math.round(hz * durMs / 1000f);
        int downs = count(fs, VirtualTouchArbiter.ACTION_DOWN);
        int ups = count(fs, VirtualTouchArbiter.ACTION_UP);
        check(Math.abs(downs - expected) <= 1, "turbo " + hz + "Hz/" + durMs + "ms downs=" + downs + " expected~" + expected);
        check(Math.abs(downs - ups) <= 1, "turbo DOWN/UP pairing downs=" + downs + " ups=" + ups);
        check(!a.isActive(1), "turbo leaves no pointer held after release");
    }

    // AC-23: held key with OS autorepeat gives exactly one Hold DOWN; UP on release.
    static void hold() {
        VirtualTouchArbiter a = new VirtualTouchArbiter(4);
        TapControls c = TapControls.hold(a, 2, 30, 5f, 6f);
        c.attach();
        List<Frame> fs = new ArrayList<>();
        add(fs, c.keyDown(30, 0L));
        for (int i = 1; i <= 6; i++) { add(fs, c.keyDown(30, i * 30L)); fs.addAll(a.tick(i * 30L)); }
        check(count(fs, VirtualTouchArbiter.ACTION_DOWN) == 1, "hold: exactly one DOWN under autorepeat");
        check(count(fs, VirtualTouchArbiter.ACTION_UP) == 0, "hold: no UP while held");
        check(a.isActive(2), "hold: pointer active while held");
        Frame up = c.keyUp(30, 500L);
        check(up != null && up.actionMasked == VirtualTouchArbiter.ACTION_UP, "hold: UP on key release");
        check(!a.isActive(2), "hold: pointer released after keyUp");
    }

    // AC-23: swipe emits one DOWN, k>=1 MOVE, one UP, ending at the configured end point.
    static void swipe() {
        VirtualTouchArbiter a = new VirtualTouchArbiter(4);
        TapControls c = TapControls.swipe(a, 3, 31, 100f, 100f, TapControls.Direction.RIGHT, 50f, 4);
        c.attach();
        List<Frame> fs = new ArrayList<>();
        add(fs, c.keyDown(31, 0L));
        add(fs, c.keyDown(31, 5L)); // autorepeat ignored
        for (long t = 1; t <= 2000 && count(fs, VirtualTouchArbiter.ACTION_UP) == 0; t++) fs.addAll(a.tick(t));
        check(count(fs, VirtualTouchArbiter.ACTION_DOWN) == 1, "swipe: one DOWN");
        check(count(fs, VirtualTouchArbiter.ACTION_MOVE) >= 1, "swipe: at least one MOVE");
        check(count(fs, VirtualTouchArbiter.ACTION_UP) == 1, "swipe: one UP");
        check(fs.get(0).actionMasked == VirtualTouchArbiter.ACTION_DOWN, "swipe: DOWN first");
        check(fs.get(fs.size() - 1).actionMasked == VirtualTouchArbiter.ACTION_UP, "swipe: UP last");
        for (int i = 1; i < fs.size() - 1; i++)
            check(fs.get(i).actionMasked == VirtualTouchArbiter.ACTION_MOVE, "swipe: only MOVE between DOWN and UP");
        Frame last = null;
        for (Frame f : fs) if (f.xs.length > 0) last = f;
        check(Math.abs(last.xs[0] - 150f) < 0.01f && Math.abs(last.ys[0] - 100f) < 0.01f,
              "swipe: ends at (150,100), got " + last.xs[0] + "," + last.ys[0]);
    }

    // AC-23: tap emits DOWN at the configured position then UP after ticking.
    static void tap() {
        VirtualTouchArbiter a = new VirtualTouchArbiter(4);
        TapControls c = TapControls.tap(a, 4, 32, 33f, 44f, 40L);
        c.attach();
        List<Frame> fs = new ArrayList<>();
        add(fs, c.keyDown(32, 0L));
        check(fs.size() == 1 && fs.get(0).actionMasked == VirtualTouchArbiter.ACTION_DOWN, "tap: DOWN on keyDown");
        check(fs.get(0).xs[0] == 33f && fs.get(0).ys[0] == 44f, "tap: DOWN at configured position");
        for (long t = 1; t <= 500 && count(fs, VirtualTouchArbiter.ACTION_UP) == 0; t++) fs.addAll(a.tick(t));
        check(count(fs, VirtualTouchArbiter.ACTION_UP) == 1, "tap: UP after tick");
        check(count(fs, VirtualTouchArbiter.ACTION_DOWN) == 1, "tap: single DOWN");
        check(!a.isActive(4), "tap: pointer released");
    }

    // Pump lifecycle with a virtual scheduler.
    static void pump() {
        final List<Runnable> queue = new ArrayList<>();
        final List<Long> delays = new ArrayList<>();
        final boolean[] need = { true };
        final int[] ticks = { 0 };
        ArbiterTickPump p = new ArbiterTickPump(
            (r, d) -> { queue.add(r); delays.add(d); },
            () -> need[0], t -> ticks[0]++, () -> 0L);
        check(!p.isRunning(), "pump: idle before work");
        check(queue.isEmpty(), "pump: nothing scheduled before ensureRunning");
        p.ensureRunning();
        p.ensureRunning();
        check(p.isRunning() && queue.size() == 1, "pump: ensureRunning idempotent");
        check(delays.get(0) == ArbiterTickPump.PERIOD_MS, "pump: scheduled at PERIOD_MS");
        for (int i = 0; i < 3; i++) queue.remove(0).run();
        check(ticks[0] == 3 && p.isRunning() && queue.size() == 1, "pump: keeps running while work pending");
        need[0] = false;
        queue.remove(0).run();
        check(!p.isRunning() && queue.isEmpty(), "pump: stops when idle");
        need[0] = true;
        p.ensureRunning();
        check(p.isRunning() && queue.size() == 1, "pump: restarts on ensureRunning");
    }

    public static void main(String[] args) {
        turbo(10f, 1000);
        turbo(5f, 2000);
        hold();
        swipe();
        tap();
        pump();
        System.out.println("TapControlsContractTest OK (" + checks + " checks)");
    }
}
