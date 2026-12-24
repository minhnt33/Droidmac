// Host-JVM replay gate for the v1 key-binding adapter (plain main(), no JUnit).
// Replays hostkeydown/hostkeyup sequences through V1KeyBindAdapter + the shared
// VirtualTouchArbiter and compares every delivered pointer against a pure port
// of the pre-arbiter held-touch builder (TouchDispatcher at eb0a637,
// macapkKeyBindDown/Up). In package com.macapk.loader to reach the
// package-private adapter; runtime/scripts/build.sh excludes runtime/java/test/.
//   javac -d /tmp/v1r runtime/java/com/macapk/loader/VirtualTouchArbiter.java runtime/java/com/macapk/loader/V1KeyBindAdapter.java runtime/java/test/V1KeyBindReplayTest.java
//   java -cp /tmp/v1r com.macapk.loader.V1KeyBindReplayTest
package com.macapk.loader;

import com.macapk.loader.VirtualTouchArbiter.Frame;

import java.util.ArrayList;
import java.util.List;

public final class V1KeyBindReplayTest {

    private static final int MAX_HELD = 8;
    private static final int W = 1920, H = 1080;
    private static int checks = 0;

    private static void check(boolean ok, String what) {
        checks++;
        if (!ok) throw new AssertionError(what);
    }

    /** Pure port of the removed builder: slot arrays, lowest-free id, compaction. */
    private static final class OldBuilder {
        final int[] key = new int[MAX_HELD], id = new int[MAX_HELD];
        final float[] x = new float[MAX_HELD], y = new float[MAX_HELD];
        int count = 0;
        long downTime = 0L;

        int indexOf(int k) { for (int i = 0; i < count; i++) if (key[i] == k) return i; return -1; }

        int allocId() {
            for (int c = 0; c < MAX_HELD; c++) {
                boolean taken = false;
                for (int i = 0; i < count; i++) if (id[i] == c) { taken = true; break; }
                if (!taken) return c;
            }
            return 0;
        }

        Snap down(int k, float px, float py, long now) {
            if (indexOf(k) >= 0 || count >= MAX_HELD) return null;
            int c = allocId();
            int idx = count++;
            if (idx == 0) downTime = now;
            key[idx] = k; id[idx] = c; x[idx] = px; y[idx] = py;
            int a = idx == 0 ? 0 : (5 | (idx << 8));
            return snap(a);
        }

        Snap up(int k) {
            int idx = indexOf(k);
            if (idx < 0) return null;
            Snap s = snap(count == 1 ? 1 : (6 | (idx << 8)));
            for (int i = idx; i < count - 1; i++) {
                key[i] = key[i + 1]; id[i] = id[i + 1]; x[i] = x[i + 1]; y[i] = y[i + 1];
            }
            count--;
            if (count == 0) downTime = 0L;
            return s;
        }

        Snap snap(int action) {
            return new Snap(action, downTime, java.util.Arrays.copyOf(id, count),
                java.util.Arrays.copyOf(x, count), java.util.Arrays.copyOf(y, count));
        }
    }

    private record Snap(int action, long downTime, int[] ids, float[] xs, float[] ys) { }

    private static boolean same(Snap o, Frame f) {
        return o.action == f.action && o.downTime == f.downTime
            && java.util.Arrays.equals(o.ids, f.pointerIds)
            && java.util.Arrays.equals(o.xs, f.xs) && java.util.Arrays.equals(o.ys, f.ys);
    }

    private static final class Replay {
        final VirtualTouchArbiter arb = new VirtualTouchArbiter(MAX_HELD);
        final OldBuilder old = new OldBuilder();
        final List<Frame> frames = new ArrayList<>();
        int realInputCalls = 0;
        long now = 1000L;

        Frame down(int k, float nx, float ny) {
            now += 7;
            Frame f = V1KeyBindAdapter.down(arb, MAX_HELD, k,
                V1KeyBindAdapter.surfacePx(nx, W), V1KeyBindAdapter.surfacePx(ny, H), now,
                () -> realInputCalls++);
            Snap o = old.down(k, nx * W, ny * H, now);
            check((f == null) == (o == null), "down(" + k + ") delivers iff the old builder did");
            if (f != null) { check(same(o, f), "down(" + k + ") frame matches old builder"); frames.add(f); }
            return f;
        }

        Frame up(int k) {
            now += 7;
            Frame f = V1KeyBindAdapter.up(arb, k, now);
            Snap o = old.up(k);
            check((f == null) == (o == null), "up(" + k + ") delivers iff the old builder did");
            if (f != null) { check(same(o, f), "up(" + k + ") frame matches old builder"); frames.add(f); }
            return f;
        }
    }

    private static void overlappingHoldsMatchOldBuilder() {
        Replay r = new Replay();
        // W, A, D with overlapping holds, an OS auto-repeat DOWN, out-of-order releases.
        Frame w = r.down(51, 0.50f, 0.25f);
        Frame a = r.down(29, 0.20f, 0.80f);
        check(r.down(29, 0.20f, 0.80f) == null, "auto-repeat DOWN of a held key is absorbed");
        check(r.down(29, 0.20f, 0.80f) == null, "second auto-repeat DOWN is absorbed too");
        Frame d = r.down(32, 0.80f, 0.80f);
        check(r.realInputCalls == 3, "noteRealInput once per started pointer, not per repeat");

        check(w.actionMasked == VirtualTouchArbiter.ACTION_DOWN, "first key is ACTION_DOWN");
        check(a.action == (VirtualTouchArbiter.ACTION_POINTER_DOWN | (1 << 8)), "second key is POINTER_DOWN idx 1");
        check(d.action == (VirtualTouchArbiter.ACTION_POINTER_DOWN | (2 << 8)), "third key is POINTER_DOWN idx 2");
        check(w.xs[0] == 0.50f * W && w.ys[0] == 0.25f * H, "tap position = normalised * surface");
        check(d.pointerCount() == 3 && d.xs[1] == 0.20f * W && d.ys[2] == 0.80f * H, "later frames carry earlier tap positions");

        check(w.downTime == a.downTime && a.downTime == d.downTime, "all pointers share one downTime");
        check(d.downTime == w.eventTime, "gesture downTime is the first key's DOWN time");

        Frame ua = r.up(29);
        check(ua.action == (VirtualTouchArbiter.ACTION_POINTER_UP | (1 << 8)) && ua.pointerCount() == 3,
            "mid release is POINTER_UP idx 1 describing the lifted pointer");
        check(ua.downTime == w.downTime, "release stays in the same gesture");
        check(r.up(29) == null, "UP of a key that is not held is dropped");
        Frame ud = r.up(32);
        check(ud.actionMasked == VirtualTouchArbiter.ACTION_POINTER_UP && ud.actionIndex == 1, "still POINTER_UP while one is held");
        Frame uw = r.up(51);
        check(uw.action == VirtualTouchArbiter.ACTION_UP && uw.pointerCount() == 1, "last release is ACTION_UP");
        check(r.arb.activeCount() == 0 && r.arb.downTime() == 0L, "gesture over after the last release");
    }

    private static void pointerIdsStayStableAcrossRelease() {
        Replay r = new Replay();
        Frame g = r.down(51, 0.1f, 0.1f);
        r.down(29, 0.2f, 0.2f);
        r.up(51);
        Frame again = r.down(32, 0.3f, 0.3f);
        check(g.pointerIds[0] == 0, "first pointer id 0");
        check(again.pointerIds[0] == 1 && again.pointerIds[1] == 0,
            "held key keeps id 1, the new key reuses the lowest free id 0 (same as old)");
    }

    private static void exhaustionIsRefusedNotDuplicated() {
        Replay r = new Replay();
        for (int k = 0; k < MAX_HELD; k++) check(r.down(100 + k, 0.1f * (k % 9), 0.5f) != null, "slot " + k);
        int calls = r.realInputCalls;
        check(r.down(200, 0.5f, 0.5f) == null, "9th key is refused");
        check(r.realInputCalls == calls, "refusal does not count as real input");
        Frame last = r.frames.get(r.frames.size() - 1);
        java.util.Set<Integer> ids = new java.util.HashSet<>();
        for (int id : last.pointerIds) ids.add(id);
        check(ids.size() == MAX_HELD, "no duplicate pointer id once the slots are full");
        for (int k = 0; k < MAX_HELD; k++) check(r.up(100 + k) != null, "release " + k);
        check(r.arb.activeCount() == 0, "all released");
    }

    private static void resetDropsGestureWithoutFrames() {
        Replay r = new Replay();
        r.down(51, 0.1f, 0.1f);
        r.down(29, 0.2f, 0.2f);
        r.arb.reset();
        r.old.count = 0; r.old.downTime = 0L;
        check(r.arb.activeCount() == 0 && r.arb.downTime() == 0L, "reset clears slots and gesture");
        Frame f = r.down(51, 0.4f, 0.4f);
        check(f.actionMasked == VirtualTouchArbiter.ACTION_DOWN && f.downTime == r.now,
            "after reset the next key starts a fresh gesture");
    }

    public static void main(String[] args) {
        overlappingHoldsMatchOldBuilder();
        pointerIdsStayStableAcrossRelease();
        exhaustionIsRefusedNotDuplicated();
        resetDropsGestureWithoutFrames();
        System.out.println("V1KeyBindReplayTest: " + checks + " checks passed");
    }
}
