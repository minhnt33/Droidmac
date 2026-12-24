// VirtualTouchArbiter -- the single owner of the synthetic touchscreen's
// gesture state. Every virtual source (bound keys, gamepad sticks/buttons,
// macros, the trackpad and pinch streams) takes a slot here, so the guest sees
// ONE gesture: one downTime, one pointer-id space, ACTION_DOWN for the first
// pointer and ACTION_POINTER_DOWN for every later one whatever its source,
// symmetric POINTER_UP / UP, and an ACTION_MOVE that carries every active
// pointer. Two sources that each built their own ACTION_DOWN would cancel each
// other's gesture on the guest side.
//
// Pure logic, no android.* dependency: it returns Frames and the dispatcher
// turns them into MotionEvents, which keeps it unit-testable on the host JVM.
// Action values are the MotionEvent constants (asserted by the dispatcher).
package com.macapk.loader;

import java.util.ArrayList;
import java.util.List;

public final class VirtualTouchArbiter {

    public static final int ACTION_DOWN = 0;
    public static final int ACTION_UP = 1;
    public static final int ACTION_MOVE = 2;
    public static final int ACTION_POINTER_DOWN = 5;
    public static final int ACTION_POINTER_UP = 6;
    public static final int ACTION_POINTER_INDEX_SHIFT = 8;

    /** One event to deliver. Arrays describe EVERY pointer active when the
     *  event is built (for an UP/POINTER_UP that includes the lifted pointer). */
    public static final class Frame {
        /** Action with the pointer index packed in for POINTER_DOWN / POINTER_UP. */
        public final int action;
        public final int actionMasked;
        public final int actionIndex;
        public final long downTime;
        public final long eventTime;
        public final int[] controlIds;
        public final int[] pointerIds;
        public final float[] xs;
        public final float[] ys;

        Frame(int actionMasked, int actionIndex, long downTime, long eventTime,
              int[] controlIds, int[] pointerIds, float[] xs, float[] ys) {
            this.actionMasked = actionMasked;
            this.actionIndex = actionIndex;
            this.action = (actionMasked == ACTION_POINTER_DOWN || actionMasked == ACTION_POINTER_UP)
                ? actionMasked | (actionIndex << ACTION_POINTER_INDEX_SHIFT)
                : actionMasked;
            this.downTime = downTime;
            this.eventTime = eventTime;
            this.controlIds = controlIds;
            this.pointerIds = pointerIds;
            this.xs = xs;
            this.ys = ys;
        }

        public int pointerCount() { return pointerIds.length; }
    }

    /** Per-frame hook for smoothing, turbo and macros. It may call down/move/up
     *  on the arbiter (re-entrant on the same thread) and return the frame it
     *  produced, or null. */
    public interface TickHook {
        Frame onTick(VirtualTouchArbiter arbiter, long now);
    }

    private final int maxSlots;
    private final int[] slotControl;
    private final int[] slotPointer;
    private final float[] slotX;
    private final float[] slotY;
    private int count = 0;
    private long downTime = 0L;
    private final List<TickHook> hooks = new ArrayList<>();

    public VirtualTouchArbiter(int maxSlots) {
        if (maxSlots < 1) throw new IllegalArgumentException("maxSlots < 1: " + maxSlots);
        this.maxSlots = maxSlots;
        slotControl = new int[maxSlots];
        slotPointer = new int[maxSlots];
        slotX = new float[maxSlots];
        slotY = new float[maxSlots];
    }

    public synchronized int activeCount() { return count; }

    public synchronized boolean isActive(int controlId) { return indexOf(controlId) >= 0; }

    /** The gesture's downTime, or 0 when no pointer is down. */
    public synchronized long downTime() { return downTime; }

    /** Start a pointer for `controlId`. Returns null, and changes nothing, when
     *  the control already holds a slot (key auto-repeat) or every slot is taken. */
    public synchronized Frame down(int controlId, float x, float y, long now) {
        if (indexOf(controlId) >= 0 || count >= maxSlots) return null;
        int idx = count++;
        if (idx == 0) downTime = now;
        slotControl[idx] = controlId;
        slotPointer[idx] = lowestFreePointerId(idx);
        slotX[idx] = x;
        slotY[idx] = y;
        return frame(idx == 0 ? ACTION_DOWN : ACTION_POINTER_DOWN, idx, now);
    }

    /** Move one pointer; the frame still carries every active pointer.
     *  Null when the control holds no slot. */
    public synchronized Frame move(int controlId, float x, float y, long now) {
        int idx = indexOf(controlId);
        if (idx < 0) return null;
        slotX[idx] = x;
        slotY[idx] = y;
        return frame(ACTION_MOVE, idx, now);
    }

    /** Release a pointer. The returned frame still describes the lifted pointer;
     *  the slot is freed (and the table compacted) before returning. Null when
     *  the control holds no slot. */
    public synchronized Frame up(int controlId, long now) {
        int idx = indexOf(controlId);
        if (idx < 0) return null;
        Frame f = frame(count == 1 ? ACTION_UP : ACTION_POINTER_UP, idx, now);
        for (int i = idx; i < count - 1; i++) {
            slotControl[i] = slotControl[i + 1];
            slotPointer[i] = slotPointer[i + 1];
            slotX[i] = slotX[i + 1];
            slotY[i] = slotY[i + 1];
        }
        count--;
        if (count == 0) downTime = 0L;
        return f;
    }

    /** Control ids of every held pointer, in slot order (a snapshot). */
    public synchronized int[] activeControlIds() {
        return java.util.Arrays.copyOf(slotControl, count);
    }

    /** Drop every pointer without producing events (teardown). */
    public synchronized void reset() {
        count = 0;
        downTime = 0L;
    }

    public synchronized void addTickHook(TickHook h) {
        if (h == null) throw new NullPointerException("hook");
        hooks.add(h);
    }

    public synchronized boolean removeTickHook(TickHook h) { return hooks.remove(h); }

    /** Run every hook once; returns the frames they produced, in hook order.
     *  Hooks run outside the lock so they may call back into the arbiter. */
    public List<Frame> tick(long now) {
        List<TickHook> snapshot;
        synchronized (this) { snapshot = new ArrayList<>(hooks); }
        List<Frame> out = new ArrayList<>();
        for (TickHook h : snapshot) {
            Frame f = h.onTick(this, now);
            if (f != null) out.add(f);
        }
        return out;
    }

    private int indexOf(int controlId) {
        for (int i = 0; i < count; i++) if (slotControl[i] == controlId) return i;
        return -1;
    }

    /** Lowest pointer id not held by any slot below `upto`. Ids are stable for a
     *  pointer's lifetime (AOSP getPointerId contract) while slot indexes
     *  compact on release, so the id cannot be the index. */
    private int lowestFreePointerId(int upto) {
        for (int id = 0; id < maxSlots; id++) {
            boolean taken = false;
            for (int i = 0; i < upto; i++) if (slotPointer[i] == id) { taken = true; break; }
            if (!taken) return id;
        }
        throw new IllegalStateException("no free pointer id with " + upto + " held");
    }

    private Frame frame(int actionMasked, int actionIndex, long now) {
        return new Frame(actionMasked, actionIndex, downTime, now,
            java.util.Arrays.copyOf(slotControl, count),
            java.util.Arrays.copyOf(slotPointer, count),
            java.util.Arrays.copyOf(slotX, count),
            java.util.Arrays.copyOf(slotY, count));
    }
}
