package com.macapk.loader;

// Contract test for P3-ARBITER-V1 (AC-21): v1 key-bind semantics over the arbiter.
// Expected values come from the old builder's contract (pixel = normalised * surface
// size, top-left origin; one gesture; POINTER_DOWN/UP with index; 8-slot refusal).
public final class V1KeyBindContractTest {
    private static int checks = 0;
    private static final int MAX = 8;

    private static void check(boolean ok, String what) {
        checks++;
        if (!ok) {
            System.err.println("FAIL: " + what);
            System.exit(1);
        }
    }

    private static int[] realInputCalls = new int[1];
    private static final Runnable REAL = () -> realInputCalls[0]++;

    private static VirtualTouchArbiter.Frame press(VirtualTouchArbiter a, int key, float x, float y, long t) {
        return V1KeyBindAdapter.down(a, MAX, key, x, y, t, REAL);
    }

    public static void main(String[] args) {
        // Tap position equals normalised * surface size, for non-square and edge values.
        float[][] bindings = { {0.0f, 0.0f}, {1.0f, 1.0f}, {0.5f, 0.25f}, {0.123f, 0.987f}, {1.0f, 0.0f} };
        int[][] sizes = { {1080, 1920}, {2400, 1080}, {800, 800}, {1, 1} };
        for (int[] s : sizes) {
            for (float[] b : bindings) {
                VirtualTouchArbiter a = new VirtualTouchArbiter(MAX);
                float px = V1KeyBindAdapter.surfacePx(b[0], s[0]);
                float py = V1KeyBindAdapter.surfacePx(b[1], s[1]);
                VirtualTouchArbiter.Frame f = press(a, 29, px, py, 100L);
                check(f != null, "down produced a frame");
                check(f.actionMasked == VirtualTouchArbiter.ACTION_DOWN, "first key is ACTION_DOWN");
                check(f.pointerCount() == 1, "one pointer");
                check(f.xs[0] == b[0] * s[0], "x = nx*width for " + b[0] + " x " + s[0]);
                check(f.ys[0] == b[1] * s[1], "y = ny*height for " + b[1] + " x " + s[1]);
                V1KeyBindAdapter.up(a, 29, 200L);
            }
        }

        // Three overlapping keys: DOWN, POINTER_DOWN, POINTER_DOWN, one downTime.
        VirtualTouchArbiter a = new VirtualTouchArbiter(MAX);
        realInputCalls[0] = 0;
        VirtualTouchArbiter.Frame f1 = press(a, 10, 100f, 110f, 1000L);
        VirtualTouchArbiter.Frame f2 = press(a, 20, 200f, 210f, 1010L);
        VirtualTouchArbiter.Frame f3 = press(a, 30, 300f, 310f, 1020L);
        check(f1.actionMasked == VirtualTouchArbiter.ACTION_DOWN, "1st DOWN");
        check(f2.actionMasked == VirtualTouchArbiter.ACTION_POINTER_DOWN && f2.actionIndex == 1, "2nd POINTER_DOWN idx1");
        check(f3.actionMasked == VirtualTouchArbiter.ACTION_POINTER_DOWN && f3.actionIndex == 2, "3rd POINTER_DOWN idx2");
        check(f2.action == (VirtualTouchArbiter.ACTION_POINTER_DOWN | (1 << VirtualTouchArbiter.ACTION_POINTER_INDEX_SHIFT)),
              "packed action carries index");
        check(f1.downTime == 1000L && f2.downTime == 1000L && f3.downTime == 1000L, "shared downTime");
        check(f3.pointerCount() == 3, "3 pointers in last frame");
        check(realInputCalls[0] == 3, "real-input callback once per started pointer");

        // Autorepeat DOWN of a held key: no frame, no callback.
        VirtualTouchArbiter.Frame rep = press(a, 20, 999f, 999f, 1030L);
        check(rep == null, "autorepeat yields no frame");
        check(realInputCalls[0] == 3, "autorepeat does not call real-input callback");
        check(a.activeCount() == 3, "autorepeat keeps 3 pointers");

        // Release the middle key: POINTER_UP index 1; others keep coordinates.
        VirtualTouchArbiter.Frame u = V1KeyBindAdapter.up(a, 20, 1100L);
        check(u != null && u.actionMasked == VirtualTouchArbiter.ACTION_POINTER_UP, "middle release is POINTER_UP");
        check(u.actionIndex == 1, "POINTER_UP index is 1");
        check(u.downTime == 1000L, "POINTER_UP keeps downTime");
        check(a.activeCount() == 2, "2 remain");
        VirtualTouchArbiter.Frame u1 = V1KeyBindAdapter.up(a, 30, 1110L);
        check(u1.actionMasked == VirtualTouchArbiter.ACTION_POINTER_UP && u1.actionIndex == 1, "key 30 now at index 1");
        check(u1.pointerCount() == 2, "frame describes both pointers");
        check(u1.xs[0] == 100f && u1.ys[0] == 110f, "remaining pointer 0 coordinates kept");
        check(u1.xs[1] == 300f && u1.ys[1] == 310f, "released pointer coordinates kept");
        VirtualTouchArbiter.Frame u0 = V1KeyBindAdapter.up(a, 10, 1120L);
        check(u0.actionMasked == VirtualTouchArbiter.ACTION_UP, "last release is UP");
        check(u0.xs[0] == 100f && u0.ys[0] == 110f, "last pointer coordinates kept");

        // Up of a never-pressed key is a no-op.
        check(V1KeyBindAdapter.up(a, 77, 1200L) == null, "up of unpressed key is null");
        check(a.activeCount() == 0, "still empty");

        // After all up, a new press is a fresh gesture.
        VirtualTouchArbiter.Frame n = press(a, 10, 5f, 6f, 2000L);
        check(n.actionMasked == VirtualTouchArbiter.ACTION_DOWN, "fresh gesture starts with DOWN");
        check(n.downTime == 2000L && n.downTime != 1000L, "fresh downTime");
        V1KeyBindAdapter.up(a, 10, 2100L);

        // 9th simultaneous key refused: no frame, no callback, no duplicate pointer id.
        VirtualTouchArbiter b = new VirtualTouchArbiter(MAX);
        realInputCalls[0] = 0;
        VirtualTouchArbiter.Frame last = null;
        for (int i = 0; i < MAX; i++) last = press(b, 100 + i, i * 10f, i * 5f, 3000L + i);
        check(realInputCalls[0] == MAX, "8 callbacks for 8 keys");
        check(last.pointerCount() == MAX, "8 pointers held");
        java.util.HashSet<Integer> ids = new java.util.HashSet<>();
        for (int id : last.pointerIds) ids.add(id);
        check(ids.size() == MAX, "8 distinct pointer ids");
        VirtualTouchArbiter.Frame ninth = press(b, 200, 1f, 1f, 3100L);
        check(ninth == null, "9th key refused");
        check(realInputCalls[0] == MAX, "9th key does not call real-input callback");
        check(b.activeCount() == MAX, "still 8 held");
        VirtualTouchArbiter.Frame rel = V1KeyBindAdapter.up(b, 200, 3200L);
        check(rel == null, "refused key has nothing to release");

        // Reset drops held state.
        b.reset();
        check(b.activeCount() == 0, "reset empties");
        check(!b.isActive(100), "reset: key no longer held");
        check(b.downTime() == 0L, "reset clears downTime");
        check(V1KeyBindAdapter.up(b, 100, 3300L) == null, "up after reset is no-op");
        VirtualTouchArbiter.Frame after = press(b, 100, 1f, 2f, 4000L);
        check(after.actionMasked == VirtualTouchArbiter.ACTION_DOWN && after.downTime == 4000L, "press after reset is a fresh DOWN");

        System.out.println("V1KeyBindContractTest OK (" + checks + " checks)");
    }
}
