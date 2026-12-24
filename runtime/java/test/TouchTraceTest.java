import com.macapk.loader.VirtualTouchArbiter;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;

public class TouchTraceTest {
    static int failures = 0;

    static void check(boolean ok, String what) {
        if (!ok) { failures++; System.err.println("FAIL: " + what); }
    }

    public static void main(String[] a) throws Exception {
        java.lang.reflect.Field en = VirtualTouchArbiter.class.getDeclaredField("traceEnabled");
        java.lang.reflect.Field sk = VirtualTouchArbiter.class.getDeclaredField("traceSink");
        en.setAccessible(true);
        sk.setAccessible(true);
        List<String> lines = new ArrayList<>();
        en.set(null, Boolean.TRUE);
        sk.set(null, (java.util.function.Consumer<String>) lines::add);

        VirtualTouchArbiter arb = new VirtualTouchArbiter(4);
        VirtualTouchArbiter.Frame[] frames = {
            arb.down(10, 1.5f, 2.5f, 100L),
            arb.down(11, 30f, 40f, 110L),
            arb.move(10, 5f, 6f, 120L),
            arb.up(11, 130L),
            arb.up(10, 140L),
        };
        String[] names = { "DOWN", "POINTER_DOWN", "MOVE", "POINTER_UP", "UP" };
        check(lines.size() == frames.length, "one trace line per frame, got " + lines.size());
        for (int i = 0; i < frames.length && i < lines.size(); i++) {
            VirtualTouchArbiter.Frame f = frames[i];
            VirtualTouchArbiter.TraceLine t = VirtualTouchArbiter.parseTrace(lines.get(i));
            check(t != null, "parseable: " + lines.get(i));
            if (t == null) continue;
            check(t.action.equals(names[i]), "action " + names[i] + " got " + t.action);
            check(t.time == f.eventTime, "time");
            check(t.index == f.actionIndex, "index");
            check(java.util.Arrays.equals(t.pointerIds, f.pointerIds), "ids " + lines.get(i));
            check(java.util.Arrays.equals(t.xs, f.xs) && java.util.Arrays.equals(t.ys, f.ys), "coords " + lines.get(i));
        }

        en.set(null, Boolean.FALSE);
        lines.clear();
        arb.down(1, 0f, 0f, 1L);
        check(lines.isEmpty(), "flag off emits nothing");
        check(VirtualTouchArbiter.parseTrace("garbage") == null, "garbage rejected");
        check(VirtualTouchArbiter.parseTrace(null) == null, "null rejected");
        check(VirtualTouchArbiter.parseTrace("[touch] t=1 act=DOWN(0) n=2 p=0:1,2") == null, "count mismatch rejected");

        final List<String> got = new ArrayList<>();
        VirtualTouchArbiter.setInputListener(new VirtualTouchArbiter.InputListener() {
            public void onMouseRel(float dx, float dy) { got.add("rel " + dx + " " + dy); }
            public void onPad(Map<String, Float> s) { got.add("pad " + s); }
        });
        float[] d = VirtualTouchArbiter.parseMouseRel("mouserel 3 -4.5".split("\\s+"));
        check(d != null && d[0] == 3f && d[1] == -4.5f, "mouserel parse");
        check(VirtualTouchArbiter.injectMouseRel(d[0], d[1]), "mouserel reaches listener");
        Map<String, Float> pad = VirtualTouchArbiter.parsePad("pad lx=0.5 ly=-1 a=1".split("\\s+"));
        check(pad != null && pad.size() == 3 && pad.get("lx") == 0.5f && pad.get("ly") == -1f && pad.get("a") == 1f, "pad parse");
        check(VirtualTouchArbiter.injectPad(pad), "pad reaches listener");
        check(got.size() == 2 && got.get(0).equals("rel 3.0 -4.5") && got.get(1).equals("pad {lx=0.5, ly=-1.0, a=1.0}"), "listener saw " + got);

        check(VirtualTouchArbiter.parseMouseRel("mouserel x 1".split(" ")) == null, "bad mouserel");
        check(VirtualTouchArbiter.parseMouseRel("mouserel NaN 1".split(" ")) == null, "NaN mouserel");
        check(VirtualTouchArbiter.parseMouseRel("mouserel 1".split(" ")) == null, "short mouserel");
        check(VirtualTouchArbiter.parsePad("pad lx".split(" ")) == null, "pad without value");
        check(VirtualTouchArbiter.parsePad("pad =1".split(" ")) == null, "pad without name");
        check(VirtualTouchArbiter.parsePad("pad a=z".split(" ")) == null, "pad bad value");

        VirtualTouchArbiter.setInputListener(null);
        check(!VirtualTouchArbiter.injectMouseRel(1f, 1f), "no listener -> false");
        check(!VirtualTouchArbiter.injectPad(pad), "no listener pad -> false");

        if (failures > 0) { System.err.println(failures + " failure(s)"); System.exit(1); }
        System.out.println("TouchTraceTest OK");
    }
}
