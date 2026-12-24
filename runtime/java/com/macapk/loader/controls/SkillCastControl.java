package com.macapk.loader.controls;

import com.macapk.loader.VirtualTouchArbiter;
import com.macapk.loader.VirtualTouchArbiter.Frame;

import org.json.JSONObject;

/**
 * MOBA skill-cast: key down puts a pointer DOWN at the skill button, ticks drag
 * it toward the current cursor position (clamped to a maximum drag radius from
 * the skill, which is how aim joysticks work), key up sends UP and the game
 * casts. Android-free; the dispatcher turns the Frames into MotionEvents.
 *
 * Not wired into TouchDispatcher here: the overlay/gamepad tasks own that.
 */
public final class SkillCastControl implements VirtualTouchArbiter.TickHook {
    public static final String TYPE = "skillcast";
    private static final float EPS = 1e-3f;

    private final VirtualTouchArbiter arbiter;
    private final int controlId;
    private final float sx, sy, maxDrag;
    private final int key;

    private boolean active;
    private boolean hasCursor;
    private float curX, curY;
    private float px, py;

    public SkillCastControl(VirtualTouchArbiter arbiter, int controlId,
                            float skillX, float skillY, float maxDrag, int key) {
        if (arbiter == null) throw new NullPointerException("arbiter");
        if (!(maxDrag > 0f)) throw new IllegalArgumentException("maxDrag must be > 0: " + maxDrag);
        this.arbiter = arbiter;
        this.controlId = controlId;
        this.sx = skillX; this.sy = skillY; this.maxDrag = maxDrag;
        this.key = key;
    }

    public int controlId() { return controlId; }

    public boolean handles(int keyCode) { return keyCode == key; }

    public synchronized boolean isActive() { return active; }

    public void attach() { arbiter.addTickHook(this); }

    public void detach() { arbiter.removeTickHook(this); }

    /** Latest cursor position (screen coordinates); applied on the next tick. */
    public synchronized void setCursor(float x, float y) {
        curX = x; curY = y; hasCursor = true;
    }

    /** DOWN at the skill. Null on key auto-repeat or when the arbiter is full. */
    public synchronized Frame keyDown(int keyCode, long now) {
        if (keyCode != key || active) return null;
        Frame f = arbiter.down(controlId, sx, sy, now);
        if (f == null) return null;
        active = true;
        px = sx; py = sy;
        return f;
    }

    /** UP wherever the pointer currently is (the cast point). */
    public synchronized Frame keyUp(int keyCode, long now) {
        if (keyCode != key || !active) return null;
        active = false;
        return arbiter.up(controlId, now);
    }

    public synchronized Frame releaseAll(long now) {
        if (!active) return null;
        active = false;
        return arbiter.up(controlId, now);
    }

    /** The cursor offset from the skill, clamped to maxDrag. */
    public synchronized float[] target() {
        if (!hasCursor) return new float[] { sx, sy };
        float dx = curX - sx, dy = curY - sy;
        float len = (float) Math.sqrt(dx * dx + dy * dy);
        if (len > maxDrag) { dx = dx / len * maxDrag; dy = dy / len * maxDrag; }
        return new float[] { sx + dx, sy + dy };
    }

    @Override
    public synchronized Frame onTick(VirtualTouchArbiter a, long now) {
        if (!active) return null;
        float[] t = target();
        if (Math.abs(t[0] - px) < EPS && Math.abs(t[1] - py) < EPS) return null;
        px = t[0]; py = t[1];
        return arbiter.move(controlId, px, py, now);
    }

    public JSONObject toJson() throws org.json.JSONException {
        JSONObject o = new JSONObject();
        o.put("type", TYPE);
        o.put("id", controlId);
        o.put("x", (double) sx);
        o.put("y", (double) sy);
        o.put("maxDrag", (double) maxDrag);
        o.put("key", key);
        return o;
    }

    /** Null when o is null or not a skillcast; IllegalArgumentException on an
     *  invalid maxDrag. */
    public static SkillCastControl fromJson(JSONObject o, VirtualTouchArbiter arbiter) {
        return fromJson(o, arbiter, 0, 0, o == null ? 0 : o.optInt("id", 0));
    }

    /** As above; with surface dimensions > 0, x and y are fractions of the
     *  surface and maxDrag a fraction of its shorter side. */
    public static SkillCastControl fromJson(JSONObject o, VirtualTouchArbiter arbiter,
                                            int surfaceW, int surfaceH, int controlId) {
        if (o == null || !TYPE.equals(o.optString("type"))) return null;
        boolean norm = surfaceW > 0 && surfaceH > 0;
        return new SkillCastControl(arbiter, controlId,
            (float) o.optDouble("x", 0) * (norm ? surfaceW : 1),
            (float) o.optDouble("y", 0) * (norm ? surfaceH : 1),
            (float) o.optDouble("maxDrag", 0) * (norm ? Math.min(surfaceW, surfaceH) : 1),
            o.optInt("key", 0));
    }
}
