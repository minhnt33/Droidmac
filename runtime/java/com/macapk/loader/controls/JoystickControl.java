package com.macapk.loader.controls;

import com.macapk.loader.VirtualTouchArbiter;
import com.macapk.loader.VirtualTouchArbiter.Frame;

import org.json.JSONObject;

/**
 * Four keys driving ONE virtual pointer around a centre, like an on-screen
 * stick. Android-free: key down/up calls and the arbiter tick hook produce
 * {@link Frame}s, and the dispatcher turns them into MotionEvents.
 *
 * The first direction key puts the pointer DOWN at the centre; the pointer then
 * walks toward the target vector (diagonals normalised to the same radius, so a
 * diagonal is not faster) at most radius/smoothTicks per tick. Whatever order
 * keys are pressed and released in, the control holds exactly one arbiter slot
 * until the last direction key is up, which sends UP. Opposing keys cancel to
 * the centre without lifting the pointer. The walk modifier scales the radius
 * while held.
 *
 * Not wired into TouchDispatcher here: the overlay/gamepad tasks own that.
 */
public final class JoystickControl implements VirtualTouchArbiter.TickHook {
    public static final String TYPE = "joystick";
    public static final float DEFAULT_WALK_SCALE = 0.5f;
    public static final int DEFAULT_SMOOTH_TICKS = 4;

    private static final int UP = 0, DOWN = 1, LEFT = 2, RIGHT = 3;
    private static final float EPS = 1e-3f;

    private final VirtualTouchArbiter arbiter;
    private final int controlId;
    private final float cx, cy, radius, walkScale;
    private final int smoothTicks;
    private final int[] keys = new int[4];
    private final int walkKey;

    private final boolean[] held = new boolean[4];
    private boolean walk;
    private boolean active;
    private float px, py;

    public JoystickControl(VirtualTouchArbiter arbiter, int controlId,
                           float cx, float cy, float radius,
                           int keyUp, int keyDown, int keyLeft, int keyRight,
                           int walkKey, float walkScale, int smoothTicks) {
        if (arbiter == null) throw new NullPointerException("arbiter");
        if (!(radius > 0f)) throw new IllegalArgumentException("radius must be > 0: " + radius);
        if (!(walkScale > 0f && walkScale <= 1f)) {
            throw new IllegalArgumentException("walkScale must be in (0,1]: " + walkScale);
        }
        if (smoothTicks < 1) throw new IllegalArgumentException("smoothTicks < 1: " + smoothTicks);
        this.arbiter = arbiter;
        this.controlId = controlId;
        this.cx = cx; this.cy = cy; this.radius = radius;
        keys[UP] = keyUp; keys[DOWN] = keyDown; keys[LEFT] = keyLeft; keys[RIGHT] = keyRight;
        this.walkKey = walkKey;
        this.walkScale = walkScale;
        this.smoothTicks = smoothTicks;
    }

    public int controlId() { return controlId; }

    /** True when keyCode is one of this joystick's four keys or its walk key. */
    public synchronized boolean handles(int keyCode) {
        return dirOf(keyCode) >= 0 || (walkKey != 0 && keyCode == walkKey);
    }

    public synchronized boolean isActive() { return active; }

    /** Register the smoothing hook on the arbiter. */
    public void attach() { arbiter.addTickHook(this); }

    public void detach() { arbiter.removeTickHook(this); }

    /** Key press. Returns the DOWN frame when this press starts the pointer,
     *  otherwise null (the pointer follows on the next ticks). */
    public synchronized Frame keyDown(int keyCode, long now) {
        if (walkKey != 0 && keyCode == walkKey) { walk = true; return null; }
        int d = dirOf(keyCode);
        if (d < 0 || held[d]) return null;
        held[d] = true;
        if (active) return null;
        Frame f = arbiter.down(controlId, cx, cy, now);
        if (f == null) {
            held[d] = false;
            return null;
        }
        active = true;
        px = cx; py = cy;
        return f;
    }

    /** Key release. Returns the UP frame when the last direction key goes up. */
    public synchronized Frame keyUp(int keyCode, long now) {
        if (walkKey != 0 && keyCode == walkKey) { walk = false; return null; }
        int d = dirOf(keyCode);
        if (d < 0 || !held[d]) return null;
        held[d] = false;
        if (!active || anyHeld()) return null;
        active = false;
        return arbiter.up(controlId, now);
    }

    /** Force-release (focus loss, profile switch). Returns UP when active. */
    public synchronized Frame releaseAll(long now) {
        for (int i = 0; i < held.length; i++) held[i] = false;
        walk = false;
        if (!active) return null;
        active = false;
        return arbiter.up(controlId, now);
    }

    public synchronized void setWalk(boolean on) { walk = on; }

    /** Current pointer position (centre when idle). */
    public synchronized float x() { return active ? px : cx; }
    public synchronized float y() { return active ? py : cy; }

    /** Where the pointer is heading: centre plus the normalised key vector
     *  scaled by the (walk-adjusted) radius. */
    public synchronized float[] target() {
        float dx = (held[RIGHT] ? 1f : 0f) - (held[LEFT] ? 1f : 0f);
        float dy = (held[DOWN] ? 1f : 0f) - (held[UP] ? 1f : 0f);
        float len = (float) Math.sqrt(dx * dx + dy * dy);
        if (len < EPS) return new float[] { cx, cy };
        float r = walk ? radius * walkScale : radius;
        return new float[] { cx + dx / len * r, cy + dy / len * r };
    }

    @Override
    public synchronized Frame onTick(VirtualTouchArbiter a, long now) {
        if (!active) return null;
        float[] t = target();
        float ddx = t[0] - px, ddy = t[1] - py;
        float dist = (float) Math.sqrt(ddx * ddx + ddy * ddy);
        if (dist < EPS) return null;
        float step = radius / smoothTicks;
        if (dist <= step) { px = t[0]; py = t[1]; }
        else { px += ddx / dist * step; py += ddy / dist * step; }
        return arbiter.move(controlId, px, py, now);
    }

    private int dirOf(int keyCode) {
        for (int i = 0; i < keys.length; i++) if (keys[i] == keyCode) return i;
        return -1;
    }

    private boolean anyHeld() {
        for (boolean b : held) if (b) return true;
        return false;
    }

    /** v2 profile {@code controls} entry. */
    public JSONObject toJson() throws org.json.JSONException {
        JSONObject o = new JSONObject();
        o.put("type", TYPE);
        o.put("id", controlId);
        o.put("cx", (double) cx);
        o.put("cy", (double) cy);
        o.put("radius", (double) radius);
        o.put("up", keys[UP]);
        o.put("down", keys[DOWN]);
        o.put("left", keys[LEFT]);
        o.put("right", keys[RIGHT]);
        o.put("walkKey", walkKey);
        o.put("walkScale", (double) walkScale);
        o.put("smoothTicks", smoothTicks);
        return o;
    }

    /** Build from a v2 controls entry. Null when o is null or not a joystick;
     *  IllegalArgumentException when a joystick entry has invalid geometry. */
    public static JoystickControl fromJson(JSONObject o, VirtualTouchArbiter arbiter) {
        return fromJson(o, arbiter, 0, 0, o == null ? 0 : o.optInt("id", 0));
    }

    /** As above; with surface dimensions > 0, cx and cy are fractions of the
     *  surface and radius a fraction of its shorter side (the convention
     *  TapControls uses for profile entries). */
    public static JoystickControl fromJson(JSONObject o, VirtualTouchArbiter arbiter,
                                           int surfaceW, int surfaceH, int controlId) {
        if (o == null || !TYPE.equals(o.optString("type"))) return null;
        boolean norm = surfaceW > 0 && surfaceH > 0;
        return new JoystickControl(arbiter, controlId,
            (float) o.optDouble("cx", 0) * (norm ? surfaceW : 1),
            (float) o.optDouble("cy", 0) * (norm ? surfaceH : 1),
            (float) o.optDouble("radius", 0) * (norm ? Math.min(surfaceW, surfaceH) : 1),
            o.optInt("up", 0), o.optInt("down", 0), o.optInt("left", 0), o.optInt("right", 0),
            o.optInt("walkKey", 0),
            (float) o.optDouble("walkScale", DEFAULT_WALK_SCALE),
            o.optInt("smoothTicks", DEFAULT_SMOOTH_TICKS));
    }
}
