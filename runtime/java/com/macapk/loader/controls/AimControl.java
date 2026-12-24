package com.macapk.loader.controls;

import com.macapk.loader.VirtualTouchArbiter;
import com.macapk.loader.VirtualTouchArbiter.Frame;

import java.util.ArrayList;
import java.util.List;

/**
 * Mouse-look on pointer capture, Android-free. While engaged, relative mouse
 * motion drags ONE virtual pointer (the aim pointer, like a thumb on the look
 * area); a left click while aiming adds a fire pointer at the aim position
 * (POINTER_DOWN, never a second ACTION_DOWN); scroll becomes a two-pointer pinch
 * centred on the cursor.
 *
 * The pinch pointers are not owned here: the caller supplies a {@link PinchSink}
 * that routes through the dispatcher's shared pinch stream, so a pinch never
 * invents its own pointer ids.
 */
public final class AimControl {
    public static final int AIM_ID = 0x28000000;
    public static final int FIRE_ID = 0x28000001;
    public static final float DEFAULT_SENSITIVITY = 1f;
    public static final float MIN_SPAN = 40f, MAX_SPAN = 600f, START_SPAN = 160f;
    public static final long PINCH_IDLE_MS = 150L;
    /** Pixels of span per unit of scroll delta. */
    public static final float SPAN_PER_SCROLL = 12f;

    /** The shared pinch stream: phase 0 begin, 1 change, 2 end. Returns null when
     *  the stream is not routed (nothing delivered), else the frames to deliver. */
    public interface PinchSink {
        List<Frame> pinch(int phase, float x0, float y0, float x1, float y1, long now);
    }

    private final VirtualTouchArbiter arbiter;
    private final float width, height;
    private final float sensitivity;

    private boolean engaged;
    private boolean aiming;
    private boolean firing;
    private float ax, ay;

    private boolean pinching;
    /** The sink the live pinch began on, so releaseAll can end it. */
    private PinchSink pinchSink;
    private float pinchCx, pinchCy, span;
    private long lastScroll;

    public AimControl(VirtualTouchArbiter arbiter, float width, float height, float sensitivity) {
        if (arbiter == null) throw new NullPointerException("arbiter");
        if (!(width > 0f && height > 0f)) {
            throw new IllegalArgumentException("surface must be > 0: " + width + "x" + height);
        }
        if (!(sensitivity > 0f) || Float.isInfinite(sensitivity)) {
            throw new IllegalArgumentException("sensitivity must be > 0: " + sensitivity);
        }
        this.arbiter = arbiter;
        this.width = width;
        this.height = height;
        this.sensitivity = sensitivity;
        this.ax = width / 2f;
        this.ay = height / 2f;
    }

    public synchronized boolean isEngaged() { return engaged; }
    public synchronized boolean isAiming() { return aiming; }
    public synchronized boolean isPinching() { return pinching; }
    public synchronized float x() { return ax; }
    public synchronized float y() { return ay; }

    /** Capture engaged / freed. Disengaging lifts every pointer this control holds. */
    public synchronized List<Frame> setEngaged(boolean on, long now) {
        if (on == engaged) return new ArrayList<>(0);
        engaged = on;
        if (on) return new ArrayList<>(0);
        return releaseAll(now);
    }

    /** Relative mouse motion. The first motion puts the aim pointer DOWN at the
     *  current aim position, then moves it; later motions only move it. */
    public synchronized List<Frame> mouseRel(float dx, float dy, long now) {
        List<Frame> out = new ArrayList<>(2);
        if (!engaged || Float.isNaN(dx) || Float.isNaN(dy)
                || Float.isInfinite(dx) || Float.isInfinite(dy)) return out;
        if (!aiming) {
            Frame d = arbiter.down(AIM_ID, ax, ay, now);
            if (d == null) return out;
            aiming = true;
            add(out, d);
        }
        ax = clamp(ax + dx * sensitivity, width);
        ay = clamp(ay + dy * sensitivity, height);
        add(out, arbiter.move(AIM_ID, ax, ay, now));
        return out;
    }

    /** Left button edge while aiming. Returns null when not aiming (the click is
     *  not this control's) or when the arbiter has no free slot. */
    public synchronized Frame fire(boolean down, long now) {
        if (down) {
            if (!engaged || !aiming || firing) return null;
            Frame f = arbiter.down(FIRE_ID, ax, ay, now);
            if (f != null) firing = true;
            return f;
        }
        if (!firing) return null;
        firing = false;
        return arbiter.up(FIRE_ID, now);
    }

    /** True when a left-click edge belongs to this control. */
    public synchronized boolean ownsClick(boolean down) {
        return down ? (engaged && aiming && !firing) : firing;
    }

    /** One scroll step at the cursor (cx, cy): a two-pointer pinch centred there.
     *  Positive delta spreads the pointers. Null when the stream is not routed. */
    public synchronized List<Frame> scroll(float delta, float cx, float cy, long now, PinchSink sink) {
        if (sink == null) throw new NullPointerException("sink");
        if (Float.isNaN(delta) || Float.isInfinite(delta) || Float.isNaN(cx) || Float.isNaN(cy)) return null;
        lastScroll = now;
        if (!pinching) {
            span = START_SPAN;
            pinchCx = cx; pinchCy = cy;
            List<Frame> out = sink.pinch(0, x0(), pinchCy, x1(), pinchCy, now);
            if (out == null) return null;
            pinching = true;
            pinchSink = sink;
            span = clampSpan(span + delta * SPAN_PER_SCROLL);
            List<Frame> all = new ArrayList<>(out);
            List<Frame> mv = sink.pinch(1, x0(), pinchCy, x1(), pinchCy, now);
            if (mv != null) all.addAll(mv);
            return all;
        }
        span = clampSpan(span + delta * SPAN_PER_SCROLL);
        return sink.pinch(1, x0(), pinchCy, x1(), pinchCy, now);
    }

    /** Ends an idle pinch. Call from the arbiter tick; empty when nothing to end. */
    public synchronized List<Frame> tick(long now, PinchSink sink) {
        if (!pinching || now - lastScroll < PINCH_IDLE_MS) return new ArrayList<>(0);
        pinching = false;
        List<Frame> out = sink.pinch(2, x0(), pinchCy, x1(), pinchCy, now);
        return out == null ? new ArrayList<Frame>(0) : out;
    }

    /** Lifts the fire and aim pointers and ends a pinch (focus loss, capture freed). */
    public synchronized List<Frame> releaseAll(long now) {
        List<Frame> out = new ArrayList<>(2);
        if (firing) { firing = false; add(out, arbiter.up(FIRE_ID, now)); }
        if (aiming) { aiming = false; add(out, arbiter.up(AIM_ID, now)); }
        if (pinching) {
            pinching = false;
            List<Frame> end = pinchSink == null ? null
                : pinchSink.pinch(2, x0(), pinchCy, x1(), pinchCy, now);
            if (end != null) out.addAll(end);
        }
        return out;
    }

    private float x0() { return clamp(pinchCx - span / 2f, width); }
    private float x1() { return clamp(pinchCx + span / 2f, width); }

    private static float clampSpan(float s) { return Math.max(MIN_SPAN, Math.min(MAX_SPAN, s)); }

    private static float clamp(float v, float max) { return Math.max(0f, Math.min(max, v)); }

    private static void add(List<Frame> out, Frame f) { if (f != null) out.add(f); }
}
