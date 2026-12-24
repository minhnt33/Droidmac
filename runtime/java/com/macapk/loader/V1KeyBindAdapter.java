// The v1 key-binding adapter: the Android-free step between a bound host key and
// the VirtualTouchArbiter. TouchDispatcher.macapkKeyBindDown/Up call it and only
// add MotionEvent delivery, which keeps the v1 behaviour testable on the host JVM
// (runtime/java/test/V1KeyBindReplayTest.java).
package com.macapk.loader;

final class V1KeyBindAdapter {
    private V1KeyBindAdapter() { }

    /** Surface pixel for a normalised binding coordinate (top-left origin). */
    static float surfacePx(float normalised, int surfaceDim) {
        return normalised * surfaceDim;
    }

    /** Key DOWN. Returns the frame to deliver, or null when nothing changes:
     *  the key already holds a pointer (OS auto-repeat must not add a second
     *  DOWN) or every slot is taken (refused, never an id reuse). `realInput`
     *  runs only when a pointer is actually started, after those checks. */
    static VirtualTouchArbiter.Frame down(VirtualTouchArbiter arbiter, int maxHeld,
            int keyCode, float px, float py, long now, Runnable realInput) {
        if (arbiter.isActive(keyCode) || arbiter.activeCount() >= maxHeld) return null;
        if (realInput != null) realInput.run();
        return arbiter.down(keyCode, px, py, now);
    }

    /** Key UP: the frame releasing the key's pointer, or null when it holds none. */
    static VirtualTouchArbiter.Frame up(VirtualTouchArbiter arbiter, int keyCode, long now) {
        return arbiter.up(keyCode, now);
    }

    /** Focus loss: the UP / POINTER_UP frames that release every held pointer, in
     *  slot order, so the guest never keeps a touch whose key-up AppKit will not
     *  deliver. Empty when nothing is held, which makes a repeat call a no-op. */
    static java.util.List<VirtualTouchArbiter.Frame> releaseAll(VirtualTouchArbiter arbiter, long now) {
        java.util.List<VirtualTouchArbiter.Frame> out = new java.util.ArrayList<>();
        for (int id : arbiter.activeControlIds()) {
            VirtualTouchArbiter.Frame f = arbiter.up(id, now);
            if (f != null) out.add(f);
        }
        return out;
    }
}
