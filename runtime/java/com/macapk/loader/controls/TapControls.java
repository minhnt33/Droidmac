package com.macapk.loader.controls;

import com.macapk.loader.VirtualTouchArbiter;
import com.macapk.loader.VirtualTouchArbiter.Frame;

import org.json.JSONException;
import org.json.JSONObject;

/**
 * The basic v2 key controls on the arbiter: {@code tap}, {@code hold},
 * {@code turbo} (repeat-tap at a rate in Hz) and {@code swipe} (a direction and
 * a length). One instance is one bound key. Android-free; the dispatcher turns
 * the returned Frames into MotionEvents.
 *
 * Every kind treats a keyDown while the key is already held as OS auto-repeat
 * and ignores it, so a held key produces exactly one gesture (turbo excepted:
 * its repeats come from the arbiter tick, never from the OS key repeat).
 * Timing runs on the {@code now} the caller passes, so a replay with a fake
 * clock is deterministic.
 */
public final class TapControls implements VirtualTouchArbiter.TickHook {
    public static final String TYPE_TAP = "tap";
    public static final String TYPE_HOLD = "hold";
    public static final String TYPE_TURBO = "turbo";
    public static final String TYPE_SWIPE = "swipe";

    public static final long DEFAULT_TAP_MS = 40L;
    public static final int DEFAULT_SWIPE_STEPS = 4;
    private static final float EPS = 1e-3f;

    public enum Kind { TAP, HOLD, TURBO, SWIPE }

    public enum Direction {
        LEFT(-1f, 0f), RIGHT(1f, 0f), UP(0f, -1f), DOWN(0f, 1f);
        final float dx, dy;
        Direction(float dx, float dy) { this.dx = dx; this.dy = dy; }

        static Direction parse(String s) {
            if (s == null) return null;
            for (Direction d : values()) if (d.name().equalsIgnoreCase(s)) return d;
            return null;
        }
    }

    private final VirtualTouchArbiter arbiter;
    private final Kind kind;
    private final int controlId;
    private final int key;
    private final float x, y;
    private final long pressMs;
    private final long periodMs;
    private final float hz;
    private final Direction dir;
    private final float length;
    private final int steps;

    private boolean keyHeld;
    private boolean pressed;
    private long upAt;
    private long nextDownAt;
    private int stepsDone;

    private TapControls(VirtualTouchArbiter arbiter, Kind kind, int controlId, int key,
                        float x, float y, long pressMs, float hz,
                        Direction dir, float length, int steps) {
        if (arbiter == null) throw new NullPointerException("arbiter");
        this.arbiter = arbiter;
        this.kind = kind;
        this.controlId = controlId;
        this.key = key;
        this.x = x; this.y = y;
        this.pressMs = pressMs;
        this.hz = hz;
        this.periodMs = hz > 0f ? Math.max(1L, Math.round(1000.0 / hz)) : 0L;
        this.dir = dir;
        this.length = length;
        this.steps = steps;
    }

    public static TapControls tap(VirtualTouchArbiter a, int controlId, int key,
                                  float x, float y, long pressMs) {
        return new TapControls(a, Kind.TAP, controlId, key, x, y, checkMs(pressMs), 0f, null, 0f, 0);
    }

    public static TapControls hold(VirtualTouchArbiter a, int controlId, int key, float x, float y) {
        return new TapControls(a, Kind.HOLD, controlId, key, x, y, 0L, 0f, null, 0f, 0);
    }

    public static TapControls turbo(VirtualTouchArbiter a, int controlId, int key,
                                    float x, float y, float hz, long pressMs) {
        if (!(hz > 0f) || Float.isInfinite(hz))
            throw new IllegalArgumentException("hz must be a finite value > 0: " + hz);
        long period = Math.max(1L, Math.round(1000.0 / hz));
        long press = Math.min(checkMs(pressMs), Math.max(1L, period / 2));
        return new TapControls(a, Kind.TURBO, controlId, key, x, y, press, hz, null, 0f, 0);
    }

    public static TapControls swipe(VirtualTouchArbiter a, int controlId, int key,
                                    float x, float y, Direction dir, float length, int steps) {
        if (dir == null) throw new IllegalArgumentException("direction required");
        if (!(length > 0f) || Float.isInfinite(length))
            throw new IllegalArgumentException("length must be a finite value > 0: " + length);
        if (steps < 1) throw new IllegalArgumentException("steps must be >= 1: " + steps);
        return new TapControls(a, Kind.SWIPE, controlId, key, x, y, 0L, 0f, dir, length, steps);
    }

    private static long checkMs(long ms) {
        if (ms < 1L) throw new IllegalArgumentException("pressMs must be >= 1: " + ms);
        return ms;
    }

    public Kind kind() { return kind; }

    public int controlId() { return controlId; }

    public boolean handles(int keyCode) { return keyCode == key; }

    public synchronized boolean isKeyHeld() { return keyHeld; }

    public void attach() { arbiter.addTickHook(this); }

    public void detach() { arbiter.removeTickHook(this); }

    /** The first DOWN of a press, or null: OS auto-repeat (key already held),
     *  another key, or a full arbiter. Turbo and swipe emit their later frames
     *  from {@link #onTick}, not here. */
    public synchronized Frame keyDown(int keyCode, long now) {
        if (keyCode != key || keyHeld) return null;
        Frame f = arbiter.down(controlId, x, y, now);
        if (f == null) return null;
        keyHeld = true;
        pressed = true;
        stepsDone = 0;
        switch (kind) {
            case TAP: upAt = now + pressMs; break;
            case TURBO: upAt = now + pressMs; nextDownAt = now + periodMs; break;
            default: break;
        }
        return f;
    }

    /** Hold releases here; a tap, turbo or swipe keeps its own timeline. */
    public synchronized Frame keyUp(int keyCode, long now) {
        if (keyCode != key || !keyHeld) return null;
        keyHeld = false;
        if (kind == Kind.HOLD && pressed) {
            pressed = false;
            return arbiter.up(controlId, now);
        }
        if (kind == Kind.TURBO && pressed) {
            pressed = false;
            return arbiter.up(controlId, now);
        }
        return null;
    }

    public synchronized Frame releaseAll(long now) {
        keyHeld = false;
        if (!pressed) return null;
        pressed = false;
        return arbiter.up(controlId, now);
    }

    @Override
    public synchronized Frame onTick(VirtualTouchArbiter a, long now) {
        switch (kind) {
            case TAP:
                if (pressed && now >= upAt) { pressed = false; return arbiter.up(controlId, now); }
                return null;
            case TURBO:
                if (pressed && now >= upAt) { pressed = false; return arbiter.up(controlId, now); }
                if (keyHeld && !pressed && now >= nextDownAt) {
                    Frame f = arbiter.down(controlId, x, y, now);
                    if (f == null) return null;
                    pressed = true;
                    upAt = now + pressMs;
                    nextDownAt += periodMs;
                    if (nextDownAt <= now) nextDownAt = now + periodMs;
                    return f;
                }
                return null;
            case SWIPE:
                if (!pressed) return null;
                if (stepsDone >= steps) { pressed = false; return arbiter.up(controlId, now); }
                stepsDone++;
                float t = (float) stepsDone / steps;
                return arbiter.move(controlId, x + dir.dx * length * t, y + dir.dy * length * t, now);
            default:
                return null;
        }
    }

    public synchronized JSONObject toJson() throws JSONException {
        JSONObject o = new JSONObject();
        o.put("type", typeName(kind));
        o.put("id", controlId);
        o.put("key", key);
        o.put("x", (double) x);
        o.put("y", (double) y);
        if (kind == Kind.TAP || kind == Kind.TURBO) o.put("pressMs", pressMs);
        if (kind == Kind.TURBO) o.put("hz", (double) hz);
        if (kind == Kind.SWIPE) {
            o.put("direction", dir.name().toLowerCase(java.util.Locale.ROOT));
            o.put("length", (double) length);
            o.put("steps", steps);
        }
        return o;
    }

    private static String typeName(Kind k) {
        switch (k) {
            case TAP: return TYPE_TAP;
            case HOLD: return TYPE_HOLD;
            case TURBO: return TYPE_TURBO;
            default: return TYPE_SWIPE;
        }
    }

    public static boolean isTapControlType(String type) {
        return TYPE_TAP.equals(type) || TYPE_HOLD.equals(type)
            || TYPE_TURBO.equals(type) || TYPE_SWIPE.equals(type);
    }

    /** Null when o is null or not one of the four types; IllegalArgumentException
     *  on a bad hz, length, direction or press time. Coordinates are absolute. */
    public static TapControls fromJson(JSONObject o, VirtualTouchArbiter arbiter) {
        return fromJson(o, arbiter, 0, 0, o == null ? 0 : o.optInt("id", 0));
    }

    /** As above, but with surface dimensions > 0 the profile's x, y are
     *  fractions of the surface (width, height) and a swipe length is a fraction
     *  of the shorter side, matching how key bindings are stored. */
    public static TapControls fromJson(JSONObject o, VirtualTouchArbiter arbiter,
                                       int surfaceW, int surfaceH, int controlId) {
        if (o == null) return null;
        String type = o.optString("type");
        if (!isTapControlType(type)) return null;
        boolean norm = surfaceW > 0 && surfaceH > 0;
        float px = (float) o.optDouble("x", 0) * (norm ? surfaceW : 1);
        float py = (float) o.optDouble("y", 0) * (norm ? surfaceH : 1);
        int key = o.optInt("key", 0);
        long press = o.optLong("pressMs", DEFAULT_TAP_MS);
        switch (type) {
            case TYPE_TAP: return tap(arbiter, controlId, key, px, py, press);
            case TYPE_HOLD: return hold(arbiter, controlId, key, px, py);
            case TYPE_TURBO:
                return turbo(arbiter, controlId, key, px, py, (float) o.optDouble("hz", 0), press);
            default: {
                Direction d = Direction.parse(o.optString("direction", null));
                float len = (float) o.optDouble("length", 0) * (norm ? Math.min(surfaceW, surfaceH) : 1);
                return swipe(arbiter, controlId, key, px, py, d, len,
                    o.optInt("steps", DEFAULT_SWIPE_STEPS));
            }
        }
    }
}
