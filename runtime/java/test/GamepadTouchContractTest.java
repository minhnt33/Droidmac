package com.macapk.loader;

import com.macapk.loader.VirtualTouchArbiter.Frame;
import com.macapk.loader.controls.AimControl;
import com.macapk.loader.controls.GamepadMapping;
import com.macapk.loader.controls.JoystickControl;
import com.macapk.loader.controls.TapControls;

import android.view.KeyEvent;

import java.util.ArrayList;
import java.util.List;

/**
 * Contract test for P3-GAMEPAD-TOUCH (AC-23): a mapped gamepad input becomes
 * touch and is consumed BEFORE native delivery; an unmapped input is delivered
 * natively only; unmapped is the default. Driven through the `pad` verb.
 */
public class GamepadTouchContractTest {
    static final int KEY_TAP = 1001, UP = 2001, DOWN = 2002, LEFT = 2003, RIGHT = 2004;

    static final List<KeyEvent> keys = new ArrayList<>();
    static final List<Frame> frames = new ArrayList<>();
    static int checks;

    static void check(boolean ok, String what) {
        checks++;
        if (!ok) throw new AssertionError(what);
    }

    @SuppressWarnings("unchecked")
    static void drain() throws Exception {
        java.lang.reflect.Field f = android.os.Handler.class.getDeclaredField("GLOBAL_QUEUE");
        f.setAccessible(true);
        java.util.Queue<Runnable> q = (java.util.Queue<Runnable>) f.get(null);
        for (Runnable r; (r = q.poll()) != null; ) r.run();
    }

    static void pad(String line) throws Exception {
        String[] p = ("pad " + line).split(" ");
        check(VirtualTouchArbiter.injectPad(VirtualTouchArbiter.parsePad(p)), "listener present: " + line);
        drain();
    }

    static void reset() { keys.clear(); frames.clear(); }

    static int keyActions(int keyCode, int action) {
        int n = 0;
        for (KeyEvent k : keys) if (k.getKeyCode() == keyCode && k.getAction() == action) n++;
        return n;
    }

    static int actions(int actionMasked) {
        int n = 0;
        for (Frame f : frames) if (f.actionMasked == actionMasked) n++;
        return n;
    }

    static void seedDisplay() throws Exception {
        Class<?> c = Class.forName("com.macapk.loader.DisplayConfig");
        for (String f : new String[] { "sRealW", "sRealH" }) {
            java.lang.reflect.Field fld = c.getDeclaredField(f);
            fld.setAccessible(true);
            fld.setInt(null, 1080);
        }
    }

    static GamepadMapping install(GamepadMapping m) {
        m.setFrameSink(frames::addAll);
        GamepadBridge.setMapping(m);
        return m;
    }

    // AC-23: a mapped button gives touch DOWN then UP at its point, and no native KeyEvent;
    //        an unmapped button gives the native KeyEvent only and no touch.
    static void mappedVsUnmappedButton() throws Exception {
        VirtualTouchArbiter arb = new VirtualTouchArbiter(8);
        GamepadMapping m = new GamepadMapping();
        m.mapButton("a", TapControls.hold(arb, 7, KEY_TAP, 100f, 200f), KEY_TAP);
        install(m);
        reset();

        pad("a=1");
        check(frames.size() == 1 && frames.get(0).actionMasked == VirtualTouchArbiter.ACTION_DOWN, "mapped a -> one DOWN");
        check(frames.get(0).xs[0] == 100f && frames.get(0).ys[0] == 200f, "touch lands at mapped point");
        pad("a=0");
        check(frames.size() == 2 && frames.get(1).actionMasked == VirtualTouchArbiter.ACTION_UP, "release -> UP after DOWN");
        check(keys.isEmpty(), "mapped a -> zero native KeyEvents");
        check(arb.activeCount() == 0, "no pointer left down");

        reset();
        pad("b=1");
        check(keyActions(KeyEvent.KEYCODE_BUTTON_B, KeyEvent.ACTION_DOWN) >= 1, "unmapped b -> native DOWN");
        pad("b=0");
        check(keyActions(KeyEvent.KEYCODE_BUTTON_B, KeyEvent.ACTION_UP) >= 1, "unmapped b -> native UP");
        check(frames.isEmpty(), "unmapped b -> zero touch frames");
        check(keyActions(KeyEvent.KEYCODE_BUTTON_A, KeyEvent.ACTION_DOWN) == 0, "mapped a never leaked natively");
    }

    // AC-23 "unmapped remains the default": an empty mapping consumes nothing and passes everything native.
    static void emptyMappingConsumesNothing() throws Exception {
        GamepadMapping m = new GamepadMapping();
        check(m.isEmpty(), "new mapping is empty");
        for (String n : GamepadMapping.BUTTON_NAMES) check(!m.consumesButton(n), "empty consumes no button " + n);
        check(!m.consumesLeftStick() && !m.consumesRightStick(), "empty consumes no stick");
        install(m);
        reset();
        pad("a=1");
        pad("a=0");
        check(keyActions(KeyEvent.KEYCODE_BUTTON_A, KeyEvent.ACTION_DOWN) >= 1, "empty mapping: a native");
        check(frames.isEmpty(), "empty mapping: zero touch");
    }

    // AC-23: left stick drives the joystick only past the deadzone.
    static void leftStickDeadzone() throws Exception {
        VirtualTouchArbiter arb = new VirtualTouchArbiter(8);
        JoystickControl joy = new JoystickControl(arb, 9, 300f, 300f, 100f, UP, DOWN, LEFT, RIGHT, 0, 0.5f, 1);
        joy.attach();
        GamepadMapping m = new GamepadMapping().mapLeftStick(joy, UP, DOWN, LEFT, RIGHT);
        check(m.consumesLeftStick() && !m.consumesRightStick(), "left stick consumed, right not");
        install(m);
        reset();

        pad("lx=0.1");
        check(frames.isEmpty() && arb.activeCount() == 0, "inside deadzone: no touch");
        pad("lx=0.9");
        check(arb.activeCount() == 1 && actions(VirtualTouchArbiter.ACTION_DOWN) == 1, "past deadzone: joystick touch down");
        pad("lx=0");
        check(arb.activeCount() == 0, "returning to center lifts the joystick");
        check(keys.isEmpty(), "stick mapped: no native key events");
    }

    // AC-23: right stick drives aim (pointer moves while held, lifts on release).
    static void rightStickAims() throws Exception {
        VirtualTouchArbiter arb = new VirtualTouchArbiter(8);
        AimControl aim = new AimControl(arb, 1000f, 1000f, 1f);
        GamepadMapping m = new GamepadMapping().mapRightStick(aim, 600f);
        check(m.consumesRightStick() && !m.consumesLeftStick(), "right stick consumed, left not");
        install(m);
        reset();

        pad("rx=0.9");
        check(m.needsTicks(), "right stick out of deadzone needs ticks");
        List<Frame> got = new ArrayList<>();
        long t = 1000L;
        Frame f;
        for (int i = 0; i < 4; i++) { t += 16L; f = m.onTick(arb, t); if (f != null) got.add(f); }
        got.addAll(frames);
        boolean sawDown = false;
        for (Frame g : got) if (g.actionMasked == VirtualTouchArbiter.ACTION_DOWN) sawDown = true;
        check(sawDown, "aim pointer goes down while stick held");
        check(aim.isAiming(), "aim engaged");
        float x0 = aim.x();
        t += 16L; m.onTick(arb, t);
        check(aim.x() > x0, "aim moves in +x with rx>0");

        pad("rx=0");
        t += 16L; m.onTick(arb, t);
        check(!aim.isAiming() && arb.activeCount() == 0, "stick released lifts aim pointer");
        check(keys.isEmpty(), "aim mapped: no native key events");
    }

    // AC-23: swapping/removing the mapping mid-hold never strands a native key or a touch pointer.
    static void installRemoveMidHold() throws Exception {
        // native key held, then a mapping that consumes it is installed, then released
        install(new GamepadMapping());
        reset();
        pad("a=1");
        int downs = keyActions(KeyEvent.KEYCODE_BUTTON_A, KeyEvent.ACTION_DOWN);
        check(downs >= 1, "a went native before mapping");
        VirtualTouchArbiter arb = new VirtualTouchArbiter(8);
        install(new GamepadMapping().mapButton("a", TapControls.hold(arb, 7, KEY_TAP, 100f, 200f), KEY_TAP));
        pad("a=0");
        drain();
        check(keyActions(KeyEvent.KEYCODE_BUTTON_A, KeyEvent.ACTION_UP) >= 1, "native key not left down after install mid-hold");

        // touch held, then mapping removed and its controls released
        reset();
        GamepadMapping m = install(new GamepadMapping().mapButton("a", TapControls.hold(arb, 7, KEY_TAP, 100f, 200f), KEY_TAP));
        pad("a=1");
        check(arb.activeCount() == 1, "mapped a held");
        GamepadBridge.setMapping(null);
        List<Frame> rel = m.releaseAll(1L);
        check(arb.activeCount() == 0, "releaseAll lifts the held pointer");
        check(rel.size() == 1 && rel.get(0).actionMasked == VirtualTouchArbiter.ACTION_UP, "release emits UP");
        check(!VirtualTouchArbiter.injectPad(new java.util.HashMap<>()), "removed mapping: verb has no listener");
    }

    public static void main(String[] args) throws Exception {
        seedDisplay();
        GamepadBridge.macapkTestKeyTap(keys::add);
        GamepadBridge.macapkTestConnect(77L, "gate pad", 0, 0);
        mappedVsUnmappedButton();
        emptyMappingConsumesNothing();
        leftStickDeadzone();
        rightStickAims();
        installRemoveMidHold();
        System.out.println("GamepadTouchContractTest OK (" + checks + " checks)");
    }
}
