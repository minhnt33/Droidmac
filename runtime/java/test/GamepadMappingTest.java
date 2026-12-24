import com.macapk.loader.GamepadBridge;
import com.macapk.loader.VirtualTouchArbiter;
import com.macapk.loader.VirtualTouchArbiter.Frame;
import com.macapk.loader.controls.GamepadMapping;
import com.macapk.loader.controls.JoystickControl;
import com.macapk.loader.controls.TapControls;

import android.view.KeyEvent;

import java.util.ArrayList;
import java.util.List;

/** Host gate for P3-GAMEPAD-TOUCH: replay with the `pad` verb. */
public class GamepadMappingTest {
    static int checks;

    static void check(boolean ok, String what) {
        checks++;
        if (!ok) throw new AssertionError(what);
    }

    static final int KEY_TAP = 1001, UP = 2001, DOWN = 2002, LEFT = 2003, RIGHT = 2004;

    static final List<KeyEvent> keys = new ArrayList<>();
    static final List<Frame> frames = new ArrayList<>();

    /** Run what route() queued for the OS main thread (the frame drain, on a bare JVM). */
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

    /** Seed the display size the way Boot does, so device registration needs no native canvas. */
    static void seedDisplay() throws Exception {
        Class<?> c = Class.forName("com.macapk.loader.DisplayConfig");
        for (String f : new String[] { "sRealW", "sRealH" }) {
            java.lang.reflect.Field fld = c.getDeclaredField(f);
            fld.setAccessible(true);
            fld.setInt(null, 1080);
        }
    }

    public static void main(String[] args) throws Exception {
        seedDisplay();
        GamepadBridge.macapkTestKeyTap(keys::add);

        // No mapping: the verb has no listener, nothing is consumed.
        check(!VirtualTouchArbiter.injectPad(new java.util.HashMap<>()), "no mapping -> no listener");

        VirtualTouchArbiter arb = new VirtualTouchArbiter(8);
        GamepadMapping m = new GamepadMapping();
        check(m.isEmpty() && !m.consumesButton("a") && !m.consumesLeftStick(), "empty mapping consumes nothing");
        m.mapButton("a", TapControls.hold(arb, 7, KEY_TAP, 100f, 200f), KEY_TAP);
        JoystickControl joy = new JoystickControl(arb, 9, 300f, 300f, 100f, UP, DOWN, LEFT, RIGHT, 0, 0.5f, 1);
        joy.attach();
        m.mapLeftStick(joy, UP, DOWN, LEFT, RIGHT);
        m.setFrameSink(frames::addAll);
        GamepadBridge.setMapping(m);

        GamepadBridge.macapkTestConnect(77L, "gate pad", 0, 0);
        reset();

        // Mapped button: a touch, no native key.
        pad("a=1");
        check(frames.size() == 1 && frames.get(0).actionMasked == VirtualTouchArbiter.ACTION_DOWN, "mapped a -> DOWN");
        check(frames.get(0).xs[0] == 100f && frames.get(0).ys[0] == 200f, "touch at the mapped point");
        check(keys.isEmpty(), "mapped a -> no native KeyEvent");
        pad("a=1");
        check(frames.size() == 1, "repeated level is not a new press");
        pad("a=0");
        check(frames.size() == 2 && frames.get(1).actionMasked == VirtualTouchArbiter.ACTION_UP, "mapped a release -> UP");
        check(keys.isEmpty(), "mapped a release -> no native KeyEvent");

        // Unmapped button: native key only.
        reset();
        pad("b=1");
        check(frames.isEmpty(), "unmapped b -> no touch frame");
        check(keyActions(KeyEvent.KEYCODE_BUTTON_B, KeyEvent.ACTION_DOWN) == 1, "unmapped b -> native DOWN");
        pad("b=0");
        check(keyActions(KeyEvent.KEYCODE_BUTTON_B, KeyEvent.ACTION_UP) == 1, "unmapped b -> native UP");
        check(frames.isEmpty(), "unmapped b release -> still no touch");

        // Left stick drives the joystick pointer, no native stick deliveries.
        reset();
        pad("lx=1");
        check(frames.size() == 1 && frames.get(0).actionMasked == VirtualTouchArbiter.ACTION_DOWN, "stick right -> joystick DOWN");
        check(joy.isActive(), "joystick active");
        for (int t = 1; t <= 4; t++) for (Frame f : arb.tick(1000L + t * 16)) frames.add(f);
        check(joy.x() > 300f, "joystick pointer moved right: " + joy.x());
        pad("lx=0");
        check(!joy.isActive(), "stick released -> joystick UP");
        check(keys.isEmpty(), "stick motion -> no key");

        // Right stick aims through the tick, and the first (empty) emit asks for the pump.
        com.macapk.loader.controls.AimControl aim =
                new com.macapk.loader.controls.AimControl(arb, 1000f, 1000f, 1f);
        int[] sinkCalls = { 0 };
        m.mapRightStick(aim, 600f);
        m.setFrameSink(fs -> { sinkCalls[0]++; frames.addAll(fs); });
        m.attach(arb);
        reset();
        pad("rx=1");
        check(sinkCalls[0] == 1 && frames.isEmpty(), "rx past deadzone -> sink asked to start ticks");
        for (Frame f : arb.tick(5000L)) frames.add(f);
        for (Frame f : arb.tick(5016L)) frames.add(f);
        check(aim.isAiming() && aim.x() > 500f, "right stick moved the aim pointer: " + aim.x());
        check(keys.isEmpty(), "right stick -> no native key");
        pad("rx=0");
        for (Frame f : arb.tick(5032L)) frames.add(f);
        check(!aim.isAiming(), "right stick released -> aim lifted");
        m.setFrameSink(frames::addAll);

        // Mixed state: a mapped, b unmapped in one verb.
        reset();
        pad("a=1 b=1");
        check(frames.size() == 1 && keyActions(KeyEvent.KEYCODE_BUTTON_B, KeyEvent.ACTION_DOWN) == 1
                && keyActions(KeyEvent.KEYCODE_BUTTON_A, KeyEvent.ACTION_DOWN) == 0, "mixed split");

        // Unknown handle: the aim state is left alone.
        com.macapk.loader.controls.AimControl aim2 =
                new com.macapk.loader.controls.AimControl(arb, 1000f, 1000f, 1f);
        GamepadMapping m2 = new GamepadMapping().mapRightStick(aim2, 600f);
        GamepadBridge.setMapping(m2);
        GamepadBridge.macapkTestState(999L, 0, new float[] { 0f, 0f, 1f, 0f, 0f, 0f, 0f, 0f });
        check(!m2.needsTicks(), "unknown handle leaves the right-stick state alone");

        // Mapping installed mid-hold: the native press's release is still native.
        GamepadBridge.setMapping(null);
        reset();
        GamepadBridge.macapkTestState(77L, 1, new float[8]);
        drain();
        check(keyActions(KeyEvent.KEYCODE_BUTTON_A, KeyEvent.ACTION_DOWN) == 1, "mid-hold: native press");
        GamepadMapping m3 = new GamepadMapping()
                .mapButton("a", TapControls.hold(arb, 8, KEY_TAP, 10f, 10f), KEY_TAP);
        m3.setFrameSink(frames::addAll);
        GamepadBridge.setMapping(m3);
        GamepadBridge.macapkTestState(77L, 0, new float[8]);
        drain();
        check(keyActions(KeyEvent.KEYCODE_BUTTON_A, KeyEvent.ACTION_UP) == 1, "mid-hold release is native UP");
        check(frames.isEmpty(), "mid-hold release makes no touch");
        // A press consumed under the mapping keeps its release consumed after the mapping is removed.
        reset();
        GamepadBridge.macapkTestState(77L, 1, new float[8]);
        GamepadBridge.setMapping(null);
        GamepadBridge.macapkTestState(77L, 0, new float[8]);
        drain();
        check(keys.isEmpty(), "consumed press: no native key on release either");

        // Removing the mapping restores the default: nothing consumed.
        GamepadBridge.setMapping(null);
        check(!VirtualTouchArbiter.injectPad(new java.util.HashMap<>()), "mapping removed -> no listener");
        reset();
        GamepadBridge.macapkTestState(77L, 1, new float[8]);
        drain();
        check(keyActions(KeyEvent.KEYCODE_BUTTON_A, KeyEvent.ACTION_DOWN) == 1 && frames.isEmpty(),
                "no mapping -> a is native again");

        GamepadBridge.macapkTestDisconnect(77L);
        System.out.println("GamepadMappingTest: " + checks + " checks passed");
    }
}
