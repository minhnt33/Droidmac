import com.macapk.loader.VirtualTouchArbiter;
import com.macapk.loader.VirtualTouchArbiter.Frame;
import com.macapk.loader.VirtualTouchArbiter.TraceLine;
import java.io.*;
import java.util.*;

/** Contract test: touch trace line format/parse, flag gating, inject listener seam. */
public class TouchTraceContractTest {
    static int checks = 0;
    static void check(boolean ok, String what) {
        checks++;
        if (!ok) { System.err.println("FAIL: " + what); System.exit(1); }
    }

    @SuppressWarnings("unchecked")
    public static void main(String[] args) throws Exception {
        if (args.length > 0 && args[0].equals("child")) { child(); return; }

        // Round-trip over real frames: DOWN, second DOWN (POINTER_DOWN idx), MOVE, POINTER_UP, UP.
        VirtualTouchArbiter a = new VirtualTouchArbiter(4);
        List<Frame> frames = new ArrayList<>();
        frames.add(a.down(10, 1.5f, 2.5f, 100));
        frames.add(a.down(11, 30f, 40f, 110));
        frames.add(a.move(10, 3.25f, 4.75f, 120));
        frames.add(a.up(10, 130));
        frames.add(a.up(11, 140));
        Set<String> names = new HashSet<>();
        for (Frame f : frames) {
            check(f != null, "frame produced");
            String line = VirtualTouchArbiter.formatTrace(f);
            check(line.startsWith("[touch] t=" + f.eventTime + " act="), "prefix/time: " + line);
            TraceLine t = VirtualTouchArbiter.parseTrace(line);
            check(t != null, "parses: " + line);
            check(t.time == f.eventTime, "time roundtrip");
            check(t.index == f.actionIndex, "index roundtrip " + line);
            check(Arrays.equals(t.pointerIds, f.pointerIds), "ids roundtrip " + line);
            check(Arrays.equals(t.xs, f.xs) && Arrays.equals(t.ys, f.ys), "coords roundtrip " + line);
            check(line.contains(" n=" + f.pointerCount() + " p="), "count field " + line);
            names.add(t.action);
        }
        check(names.equals(new HashSet<>(Arrays.asList("DOWN", "MOVE", "POINTER_DOWN", "POINTER_UP", "UP"))),
            "all five action names seen: " + names);
        // Exact documented format and multi-pointer slot ordering.
        Frame two = frames.get(2);
        TraceLine t2 = VirtualTouchArbiter.parseTrace(VirtualTouchArbiter.formatTrace(two));
        check(t2.pointerIds.length == 2 && t2.xs[0] == 3.25f && t2.xs[1] == 30f, "slot order preserved");
        check(VirtualTouchArbiter.formatTrace(frames.get(0)).matches(
            "\\[touch\\] t=100 act=DOWN\\(0\\) n=1 p=\\d+:1\\.5,2\\.5"), "exact single-pointer format");
        check(VirtualTouchArbiter.formatTrace(two).matches(
            "\\[touch\\] t=120 act=MOVE\\(\\d+\\) n=2 p=\\d+:3\\.25,4\\.75;\\d+:30\\.0,40\\.0"), "exact two-pointer format");

        // Malformed rejected.
        String[] bad = { null, "", "hello", "[touch] t=abc act=DOWN(0) n=1 p=0:1,2",
            "[touch] t=1 act=DOWN(0) n=2 p=0:1,2", "[touch] t=1 act=DOWN(0) n=1 p=0:1",
            "[touch] t=1 act=DOWN(0) n=1 p=0:x,2", "[touch] t=1 act=DOWN n=1 p=0:1,2",
            "t=1 act=DOWN(0) n=1 p=0:1,2" };
        for (String b : bad) check(VirtualTouchArbiter.parseTrace(b) == null, "rejects: " + b);

        // Flag gating via child JVMs.
        String off = runChild(null);
        check(!off.contains("[touch]"), "flag off: no trace output, got: " + off);
        String on = runChild("-Ddroidmac.trace.touch=1");
        int n = 0;
        for (String l : on.split("\n")) if (l.startsWith("[touch]")) {
            n++;
            check(VirtualTouchArbiter.parseTrace(l) != null, "emitted line parseable: " + l);
        }
        check(n == 2, "flag on: one line per frame (down, up) expected 2, got " + n + ": " + on);

        // Inject listener seam (verb parsing + delivery).
        check(!VirtualTouchArbiter.injectMouseRel(1, 2), "no listener -> false");
        check(!VirtualTouchArbiter.injectPad(new HashMap<>()), "no listener pad -> false");
        final float[] got = new float[2];
        final Map<String, Float>[] pad = new Map[1];
        VirtualTouchArbiter.setInputListener(new VirtualTouchArbiter.InputListener() {
            public void onMouseRel(float dx, float dy) { got[0] = dx; got[1] = dy; }
            public void onPad(Map<String, Float> s) { pad[0] = s; }
        });
        float[] mr = VirtualTouchArbiter.parseMouseRel("mouserel 3 -4.5".split(" "));
        check(mr != null && mr[0] == 3f && mr[1] == -4.5f, "parseMouseRel");
        check(VirtualTouchArbiter.injectMouseRel(mr[0], mr[1]) && got[0] == 3f && got[1] == -4.5f, "mouserel delivered");
        Map<String, Float> p = VirtualTouchArbiter.parsePad("pad lx=0.5 ly=-1 a=1".split(" "));
        check(p != null && p.size() == 3 && p.get("lx") == 0.5f && p.get("ly") == -1f && p.get("a") == 1f, "parsePad");
        check(new ArrayList<>(p.keySet()).equals(Arrays.asList("lx", "ly", "a")), "pad order kept");
        check(VirtualTouchArbiter.injectPad(p) && pad[0] == p, "pad delivered");
        check(VirtualTouchArbiter.parseMouseRel("mouserel 1".split(" ")) == null, "mouserel missing arg");
        check(VirtualTouchArbiter.parseMouseRel("mouserel a b".split(" ")) == null, "mouserel non-numeric");
        check(VirtualTouchArbiter.parsePad("pad lx".split(" ")) == null, "pad missing '='");
        check(VirtualTouchArbiter.parsePad("pad".split(" ")) == null, "pad no pairs");
        VirtualTouchArbiter.setInputListener(null);
        check(!VirtualTouchArbiter.injectMouseRel(1, 1), "listener cleared");

        System.out.println("TouchTraceContractTest OK (" + checks + " checks)");
    }

    static void child() {
        VirtualTouchArbiter a = new VirtualTouchArbiter(2);
        a.down(1, 5f, 6f, 1);
        a.up(1, 2);
    }

    static String runChild(String flag) throws Exception {
        String java = System.getProperty("java.home") + "/bin/java";
        List<String> cmd = new ArrayList<>();
        cmd.add(java);
        if (flag != null) cmd.add(flag);
        cmd.addAll(Arrays.asList("-cp", System.getProperty("java.class.path"), "TouchTraceContractTest", "child"));
        ProcessBuilder pb = new ProcessBuilder(cmd).redirectErrorStream(true);
        pb.environment().remove("DROIDMAC_TRACE_TOUCH");
        Process pr = pb.start();
        StringBuilder sb = new StringBuilder();
        try (BufferedReader r = new BufferedReader(new InputStreamReader(pr.getInputStream()))) {
            String l; while ((l = r.readLine()) != null) sb.append(l).append('\n');
        }
        pr.waitFor();
        return sb.toString();
    }
}
