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
        Frame f = new Frame(actionMasked, actionIndex, downTime, now,
            java.util.Arrays.copyOf(slotControl, count),
            java.util.Arrays.copyOf(slotPointer, count),
            java.util.Arrays.copyOf(slotX, count),
            java.util.Arrays.copyOf(slotY, count));
        if (traceEnabled) traceSink.accept(formatTrace(f));
        return f;
    }

    // ---- DROIDMAC_TRACE_TOUCH ---------------------------------------------
    //
    // DROIDMAC_TRACE_TOUCH=1 (env, read once; or -Ddroidmac.trace.touch=1)
    // prints one line per emitted Frame:
    //
    //   [touch] t=<eventTimeMs> act=<NAME>(<idx>) n=<count> p=<id>:<x>,<y>;<id>:<x>,<y>
    //
    // NAME is DOWN|UP|MOVE|POINTER_DOWN|POINTER_UP, idx is the action index
    // (the pointer the event is about), n the pointer count, and p lists every
    // pointer in slot order by pointer id with coordinates as Float.toString.
    // Off, the cost is one boolean check per frame.

    static volatile boolean traceEnabled = readTraceFlag();
    static volatile java.util.function.Consumer<String> traceSink = System.err::println;

    private static boolean readTraceFlag() {
        return "1".equals(System.getenv("DROIDMAC_TRACE_TOUCH"))
            || "1".equals(System.getProperty("droidmac.trace.touch"));
    }

    static String actionName(int actionMasked) {
        switch (actionMasked) {
            case ACTION_DOWN: return "DOWN";
            case ACTION_UP: return "UP";
            case ACTION_MOVE: return "MOVE";
            case ACTION_POINTER_DOWN: return "POINTER_DOWN";
            case ACTION_POINTER_UP: return "POINTER_UP";
            default: return "ACTION_" + actionMasked;
        }
    }

    public static String formatTrace(Frame f) {
        StringBuilder sb = new StringBuilder(64);
        sb.append("[touch] t=").append(f.eventTime)
          .append(" act=").append(actionName(f.actionMasked)).append('(').append(f.actionIndex).append(')')
          .append(" n=").append(f.pointerCount()).append(" p=");
        for (int i = 0; i < f.pointerCount(); i++) {
            if (i > 0) sb.append(';');
            sb.append(f.pointerIds[i]).append(':').append(f.xs[i]).append(',').append(f.ys[i]);
        }
        return sb.toString();
    }

    /** One parsed trace line. Null from {@link #parseTrace} when the line is not one. */
    public static final class TraceLine {
        public final long time;
        public final String action;
        public final int index;
        public final int[] pointerIds;
        public final float[] xs;
        public final float[] ys;

        TraceLine(long time, String action, int index, int[] ids, float[] xs, float[] ys) {
            this.time = time; this.action = action; this.index = index;
            this.pointerIds = ids; this.xs = xs; this.ys = ys;
        }
    }

    public static TraceLine parseTrace(String line) {
        if (line == null) return null;
        java.util.regex.Matcher m = TRACE_RE.matcher(line.trim());
        if (!m.matches()) return null;
        try {
            int n = Integer.parseInt(m.group(4));
            String body = m.group(5);
            String[] parts = body.isEmpty() ? new String[0] : body.split(";");
            if (parts.length != n) return null;
            int[] ids = new int[n];
            float[] xs = new float[n];
            float[] ys = new float[n];
            for (int i = 0; i < n; i++) {
                String[] a = parts[i].split("[:,]");
                if (a.length != 3) return null;
                ids[i] = Integer.parseInt(a[0]);
                xs[i] = Float.parseFloat(a[1]);
                ys[i] = Float.parseFloat(a[2]);
            }
            return new TraceLine(Long.parseLong(m.group(1)), m.group(2),
                Integer.parseInt(m.group(3)), ids, xs, ys);
        } catch (NumberFormatException e) {
            return null;
        }
    }

    private static final java.util.regex.Pattern TRACE_RE = java.util.regex.Pattern.compile(
        "\\[touch\\] t=(-?\\d+) act=([A-Z_0-9]+)\\((\\d+)\\) n=(\\d+) p=(.*)");

    // ---- inject verbs above the mapping layer -----------------------------
    //
    // `mouserel dx dy` and `pad <name>=<value> ...` (e.g. `pad lx=0.5 ly=-1 a=1`)
    // enter where real relative-mouse and gamepad input enter, ABOVE any
    // binding / mapping, so whatever consumes them sees the injected input.
    // Axis and button names are free-form; the consumer interprets them.

    /** The mapping layer's hook for injected relative-mouse and gamepad input. */
    public interface InputListener {
        void onMouseRel(float dx, float dy);
        void onPad(java.util.Map<String, Float> state);
    }

    private static volatile InputListener inputListener;

    public static void setInputListener(InputListener l) { inputListener = l; }

    // The gamepad mapping gets its own slot so it never displaces pointer
    // capture's relative-mouse listener (or the reverse). injectPad prefers it.
    private static volatile InputListener padListener;

    public static void setPadListener(InputListener l) { padListener = l; }

    /** Parse `mouserel dx dy` tokens (verb first); null when malformed or non-finite. */
    public static float[] parseMouseRel(String[] p) {
        if (p == null || p.length < 3 || !"mouserel".equals(p[0])) return null;
        try {
            float dx = Float.parseFloat(p[1]);
            float dy = Float.parseFloat(p[2]);
            if (Float.isNaN(dx) || Float.isInfinite(dx) || Float.isNaN(dy) || Float.isInfinite(dy)) return null;
            return new float[] { dx, dy };
        } catch (NumberFormatException e) {
            return null;
        }
    }

    /** Parse `pad name=value ...` tokens (verb first), in order; null when malformed. */
    public static java.util.Map<String, Float> parsePad(String[] p) {
        if (p == null || p.length < 2 || !"pad".equals(p[0])) return null;
        java.util.Map<String, Float> out = new java.util.LinkedHashMap<>();
        try {
            for (int i = 1; i < p.length; i++) {
                int eq = p[i].indexOf('=');
                if (eq <= 0 || eq == p[i].length() - 1) return null;
                float v = Float.parseFloat(p[i].substring(eq + 1));
                if (Float.isNaN(v) || Float.isInfinite(v)) return null;
                out.put(p[i].substring(0, eq), v);
            }
        } catch (NumberFormatException e) {
            return null;
        }
        return out;
    }

    /** Deliver to the listener; false when none is registered. */
    public static boolean injectMouseRel(float dx, float dy) {
        InputListener l = inputListener;
        if (l == null) return false;
        l.onMouseRel(dx, dy);
        return true;
    }

    public static boolean injectPad(java.util.Map<String, Float> state) {
        InputListener l = padListener != null ? padListener : inputListener;
        if (l == null) return false;
        l.onPad(state);
        return true;
    }
}
