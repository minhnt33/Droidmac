package com.macapk.loader.controls;

import com.macapk.loader.VirtualTouchArbiter;
import com.macapk.loader.VirtualTouchArbiter.Frame;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.function.Consumer;

/**
 * Gamepad to touch: buttons drive taps, the left stick drives a joystick
 * control and the right stick drives aim. Android-free and clocked by the
 * {@code now} the caller passes, like the other controls.
 *
 * Consume-before-native: the caller asks {@link #consumesButton} /
 * {@link #consumesLeftStick} / {@link #consumesRightStick} BEFORE delivering
 * an input natively, and delivers natively only what is not consumed. A mapped
 * input therefore never reaches the app as a KeyEvent or joystick MotionEvent
 * as well, so a game with native pad support is not double-driven. An empty
 * mapping consumes nothing: unmapped is the default.
 *
 * Button and axis names are the ones the {@code pad} inject verb uses:
 * a b x y l1 r1 l2 r2 thumbl thumbr start select mode, and lx ly rx ry
 * (Android sign convention: y is down-positive).
 */
public final class GamepadMapping implements VirtualTouchArbiter.TickHook {
    /** In GamepadBridge's BTN_* bit order. */
    public static final String[] BUTTON_NAMES = {
        "a", "b", "x", "y", "l1", "r1", "l2", "r2", "thumbl", "thumbr", "start", "select", "mode"
    };
    public static final float DEADZONE = 0.3f;
    public static final float PRESS_THRESHOLD = 0.5f;
    public static final float DEFAULT_AIM_PX_PER_SEC = 600f;
    private static final long MAX_TICK_DT_MS = 50L;

    /** Where inject-verb input that is NOT mapped goes: the native delivery. */
    public interface Native {
        void button(String name, boolean down);
        void axis(String name, float value);
        /** Called once after every {@link #onPad}; a place to flush a batch. */
        void end();
    }

    private final Map<String, TapControls> buttons = new HashMap<>();
    private final Map<String, Integer> buttonKeys = new HashMap<>();
    private final Map<String, Boolean> padDown = new HashMap<>();
    private final Map<String, Float> padAxes = new HashMap<>();

    private JoystickControl stick;
    private int kUp, kDown, kLeft, kRight;
    private final boolean[] dirHeld = new boolean[4];

    private AimControl aim;
    private float aimSpeed = DEFAULT_AIM_PX_PER_SEC;
    private float rx, ry;
    private long lastAimTick;

    private Consumer<List<Frame>> sink;

    public static boolean isButtonName(String name) {
        return indexOfButton(name) >= 0;
    }

    private static int indexOfButton(String name) {
        if (name == null) return -1;
        for (int i = 0; i < BUTTON_NAMES.length; i++) if (BUTTON_NAMES[i].equals(name)) return i;
        return -1;
    }

    private static String norm(String name) {
        return name == null ? null : name.toLowerCase(Locale.ROOT);
    }

    /** Map a button to a tap-style control; {@code keyCode} is the key that control binds. */
    public synchronized GamepadMapping mapButton(String name, TapControls control, int keyCode) {
        String n = norm(name);
        if (!isButtonName(n)) throw new IllegalArgumentException("unknown gamepad button: " + name);
        if (control == null) throw new NullPointerException("control");
        buttons.put(n, control);
        buttonKeys.put(n, keyCode);
        return this;
    }

    /** Left stick drives {@code joystick}; the four key codes are the ones it binds. */
    public synchronized GamepadMapping mapLeftStick(JoystickControl joystick,
                                                    int up, int down, int left, int right) {
        if (joystick == null) throw new NullPointerException("joystick");
        stick = joystick;
        kUp = up; kDown = down; kLeft = left; kRight = right;
        return this;
    }

    /** Right stick aims: full deflection moves {@code pxPerSec} surface pixels per second. */
    public synchronized GamepadMapping mapRightStick(AimControl aimControl, float pxPerSec) {
        if (aimControl == null) throw new NullPointerException("aim");
        if (!(pxPerSec > 0f) || Float.isInfinite(pxPerSec))
            throw new IllegalArgumentException("pxPerSec must be a finite value > 0: " + pxPerSec);
        aim = aimControl;
        aimSpeed = pxPerSec;
        return this;
    }

    /** Where frames produced outside a caller's own return value (the aim
     *  tick's earlier frames, an inject-verb press) are delivered. */
    public synchronized void setFrameSink(Consumer<List<Frame>> frameSink) { sink = frameSink; }

    /** Hand frames to the frame sink. An empty list still reaches the sink while
     *  the aim stick is out of the deadzone, so the sink can start the tick
     *  pump that moves the aim pointer (no frame exists yet to start it). */
    public void emit(List<Frame> frames) {
        Consumer<List<Frame>> s;
        boolean ticks;
        synchronized (this) { s = sink; ticks = needsTicks(); }
        if (s == null || frames == null) return;
        if (!frames.isEmpty() || ticks) s.accept(frames);
    }

    public synchronized boolean consumesButton(String name) {
        return buttons.containsKey(norm(name));
    }

    public synchronized boolean consumesLeftStick() { return stick != null; }

    public synchronized boolean consumesRightStick() { return aim != null; }

    public synchronized boolean isEmpty() {
        return buttons.isEmpty() && stick == null && aim == null;
    }

    /** Attach the tick hook that moves the aim pointer while the right stick is held. */
    public void attach(VirtualTouchArbiter arbiter) { arbiter.addTickHook(this); }

    public void detach(VirtualTouchArbiter arbiter) { arbiter.removeTickHook(this); }

    /** A mapped button edge. Empty list when the button is not mapped or the
     *  edge starts nothing (auto-repeat, full arbiter). */
    public synchronized List<Frame> button(String name, boolean down, long now) {
        List<Frame> out = new ArrayList<>(1);
        String n = norm(name);
        TapControls c = buttons.get(n);
        if (c == null) return out;
        int key = buttonKeys.get(n);
        add(out, down ? c.keyDown(key, now) : c.keyUp(key, now));
        return out;
    }

    /** New left/right stick values. Left drives the joystick's four direction
     *  keys past the deadzone; right is remembered for the aim tick. */
    public synchronized List<Frame> sticks(float lx, float ly, float rxNow, float ryNow, long now) {
        List<Frame> out = new ArrayList<>(2);
        rx = finite(rxNow);
        ry = finite(ryNow);
        if (stick == null) return out;
        lx = finite(lx);
        ly = finite(ly);
        boolean[] want = { ly < -DEADZONE, ly > DEADZONE, lx < -DEADZONE, lx > DEADZONE };
        int[] keys = { kUp, kDown, kLeft, kRight };
        for (int i = 0; i < 4; i++) {
            if (want[i] == dirHeld[i]) continue;
            dirHeld[i] = want[i];
            add(out, want[i] ? stick.keyDown(keys[i], now) : stick.keyUp(keys[i], now));
        }
        return out;
    }

    /** One {@code pad} inject-verb state: mapped inputs become touch frames
     *  (through the frame sink), unmapped ones go to {@code nativeSink} and
     *  nothing else. */
    public void onPad(Map<String, Float> state, long now, Native nativeSink) {
        if (state == null) return;
        List<Frame> frames = new ArrayList<>();
        synchronized (this) {
            boolean sticksSeen = false;
            for (Map.Entry<String, Float> e : state.entrySet()) {
                String n = norm(e.getKey());
                float v = finite(e.getValue() == null ? 0f : e.getValue());
                if (isButtonName(n)) {
                    boolean down = v >= PRESS_THRESHOLD;
                    Boolean was = padDown.put(n, down);
                    if (was != null && was == down || (was == null && !down)) continue;
                    if (buttons.containsKey(n)) frames.addAll(button(n, down, now));
                    else if (nativeSink != null) nativeSink.button(n, down);
                } else if (n.equals("lx") || n.equals("ly") || n.equals("rx") || n.equals("ry")) {
                    padAxes.put(n, v);
                    sticksSeen = true;
                    boolean left = n.charAt(0) == 'l';
                    boolean mapped = left ? stick != null : aim != null;
                    if (!mapped && nativeSink != null) nativeSink.axis(n, v);
                }
            }
            if (sticksSeen) {
                frames.addAll(sticks(axis("lx"), axis("ly"), axis("rx"), axis("ry"), now));
            }
        }
        emit(frames);
        if (nativeSink != null) nativeSink.end();
    }

    private float axis(String n) {
        Float v = padAxes.get(n);
        return v == null ? 0f : v;
    }

    /** Moves the aim pointer while the right stick is held; lifts it on release.
     *  Earlier frames of a tick (the aim DOWN) go to the frame sink, the last is returned. */
    @Override
    public Frame onTick(VirtualTouchArbiter arbiter, long now) {
        List<Frame> frames = new ArrayList<>(2);
        synchronized (this) {
            if (aim == null) return null;
            float mag = (float) Math.sqrt(rx * rx + ry * ry);
            if (mag <= DEADZONE) {
                lastAimTick = 0L;
                frames.addAll(aim.setEngaged(false, now));
            } else {
                long dt = lastAimTick == 0L ? 16L : Math.min(MAX_TICK_DT_MS, Math.max(0L, now - lastAimTick));
                lastAimTick = now;
                aim.setEngaged(true, now);
                float k = aimSpeed * dt / 1000f;
                frames.addAll(aim.mouseRel(rx * k, ry * k, now));
            }
        }
        if (frames.isEmpty()) return null;
        Frame last = frames.remove(frames.size() - 1);
        emit(frames);
        return last;
    }

    /** True while the right stick holds the aim pointer or is out of the deadzone. */
    public synchronized boolean needsTicks() {
        return aim != null && (aim.isAiming() || Math.hypot(rx, ry) > DEADZONE);
    }

    /** Force-release every mapped control (focus loss, profile switch, pad disconnect). */
    public synchronized List<Frame> releaseAll(long now) {
        List<Frame> out = new ArrayList<>();
        for (TapControls c : buttons.values()) add(out, c.releaseAll(now));
        if (stick != null) {
            java.util.Arrays.fill(dirHeld, false);
            add(out, stick.releaseAll(now));
        }
        if (aim != null) out.addAll(aim.releaseAll(now));
        padDown.clear();
        padAxes.clear();
        rx = 0f;
        ry = 0f;
        lastAimTick = 0L;
        return out;
    }

    private static float finite(float v) {
        return Float.isNaN(v) || Float.isInfinite(v) ? 0f : v;
    }

    private static void add(List<Frame> out, Frame f) { if (f != null) out.add(f); }
}
