package com.macapk.loader;

import java.util.List;

/** Focus loss releases every held key-bound pointer with proper UP frames. */
public final class V1KeyBindReleaseAllTest {
    private static void check(boolean ok, String what) {
        if (!ok) throw new AssertionError(what);
    }

    public static void main(String[] args) {
        VirtualTouchArbiter a = new VirtualTouchArbiter(8);
        check(V1KeyBindAdapter.releaseAll(a, 1L).isEmpty(), "nothing held -> no frames");

        a.down(29, 10f, 10f, 1L);
        a.down(30, 20f, 20f, 2L);
        a.down(31, 30f, 30f, 3L);
        List<VirtualTouchArbiter.Frame> frames = V1KeyBindAdapter.releaseAll(a, 10L);
        check(frames.size() == 3, "one frame per held pointer, got " + frames.size());
        check(frames.get(0).actionMasked == VirtualTouchArbiter.ACTION_POINTER_UP, "first is POINTER_UP");
        check(frames.get(1).actionMasked == VirtualTouchArbiter.ACTION_POINTER_UP, "second is POINTER_UP");
        check(frames.get(2).actionMasked == VirtualTouchArbiter.ACTION_UP, "last is UP");
        check(a.activeCount() == 0, "arbiter empty after release");
        check(V1KeyBindAdapter.releaseAll(a, 11L).isEmpty(), "second release is a no-op");
        System.out.println("V1KeyBindReleaseAllTest OK");
    }
}
