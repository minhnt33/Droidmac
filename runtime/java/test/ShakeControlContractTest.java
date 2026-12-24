package test;

import com.macapk.loader.TiltControl;
import com.macapk.loader.controls.ShakeControl;

import java.lang.reflect.Field;
import java.util.ArrayList;
import java.util.List;

/**
 * Contract test for P3-SHAKE (AC-23): a Shake control pushes a burst through
 * TiltControl.pushSample, and a listener reading TiltControl.sample (the sensor
 * path) sees it. Plain main; nonzero exit on failure.
 *
 * Time is virtual for the burst checks (a pacer that advances a counter and a
 * sink that substitutes the virtual nanos), so nothing here depends on a clock.
 * Tilt Control is enabled by reflection on its private flag because
 * setEnabled calls the JNI-only NativeLog.
 */
public final class ShakeControlContractTest {
    private static int checks = 0;
    private static int failures = 0;

    private static void check(boolean ok, String what) {
        checks++;
        if (!ok) { failures++; System.err.println("FAIL: " + what); }
    }

    private static void setEnabledFlag(boolean on) throws Exception {
        Field f = TiltControl.class.getDeclaredField("sEnabled");
        f.setAccessible(true);
        f.setBoolean(null, on);
    }

    private static float[] read(long nanos) {
        float[] out = new float[4];
        TiltControl.sample(nanos, out);
        return out;
    }

    /** One observation by the sensor-path listener right after a push. */
    private static final class Obs {
        final long nanos; final float[] s;
        Obs(long nanos, float[] s) { this.nanos = nanos; this.s = s; }
    }

    private static final long T0 = 5_000_000_000L;

    /** Run the burst through ShakeControl.play with virtual time, onto the
     *  production tilt sink; a listener samples TiltControl after every push. */
    private static List<Obs> runBurst() throws Exception {
        final List<Obs> seen = new ArrayList<>();
        final long[] virtualMs = {0};
        final ShakeControl.Sink inner = ShakeControl.tiltSink();
        ShakeControl.Sink sink = (dr, dp, ignoredNanos) -> {
            long n = T0 + virtualMs[0] * 1_000_000L;
            inner.push(dr, dp, n);
            seen.add(new Obs(n, read(n)));
        };
        ShakeControl.play(sink, ms -> virtualMs[0] += ms);
        return seen;
    }

    private static void joinShakeThreads() throws Exception {
        for (Thread t : new ArrayList<>(Thread.getAllStackTraces().keySet())) {
            if ("Mac.apk-Shake".equals(t.getName())) t.join();
        }
    }

    public static void main(String[] args) throws Exception {
        // ---- shake while off does nothing and reports so
        setEnabledFlag(false);
        float[] offBefore = read(T0);
        check(!ShakeControl.shake(), "shake() returns false while Tilt Control is off");
        joinShakeThreads();
        float[] offAfter = read(T0);
        check(java.util.Arrays.equals(offBefore, offAfter), "off: TiltControl sample unchanged by shake()");
        check(offAfter[0] == 0f && offAfter[1] == 0f, "off: pose stays at rest");

        // ---- burst from rest
        setEnabledFlag(true);
        TiltControl.setPose(0f, 0f);
        float[] pre = read(T0);
        List<Obs> seen = runBurst();

        check(seen.size() > 2, "burst delivers a multi-sample sequence to the listener (got " + seen.size() + ")");

        boolean strict = true;
        for (int i = 1; i < seen.size(); i++) if (seen.get(i).nanos <= seen.get(i - 1).nanos) strict = false;
        check(strict, "timestamps strictly increase");
        long spanMs = seen.isEmpty() ? -1 : (seen.get(seen.size() - 1).nanos - seen.get(0).nanos) / 1_000_000L;
        check(spanMs > 0 && spanMs <= ShakeControl.DURATION_MS, "burst duration bounded by DURATION_MS (span " + spanMs + " ms)");

        // amplitude: non-zero during the burst, decaying (first half peak > second half peak)
        int half = seen.size() / 2;
        float peakFirst = 0f, peakSecond = 0f;
        for (int i = 0; i < seen.size(); i++) {
            float a = Math.max(Math.abs(seen.get(i).s[0]), Math.abs(seen.get(i).s[1]));
            if (i < half) peakFirst = Math.max(peakFirst, a); else peakSecond = Math.max(peakSecond, a);
        }
        check(peakFirst > 0f, "amplitude non-zero during the burst");
        check(peakSecond < peakFirst, "amplitude decays (" + peakFirst + " -> " + peakSecond + ")");

        // non-zero angular rate reported during the burst
        boolean rate = false;
        for (Obs o : seen) if (o.s[2] != 0f || o.s[3] != 0f) rate = true;
        check(rate, "non-zero rate/gyro reported during the burst");

        // ends exactly at the pre-shake pose
        float[] last = seen.get(seen.size() - 1).s;
        check(last[0] == pre[0] && last[1] == pre[1], "burst ends exactly at the pre-shake pose (rest)");
        float[] post = read(T0 + 10_000_000_000L);
        check(post[0] == pre[0] && post[1] == pre[1], "pose after burst equals pose before");

        // non-shake state unchanged: a held pose is shaken around, then restored
        TiltControl.setPose(10f, -5f);
        float[] held = read(T0 + 20_000_000_000L);
        List<Obs> seen2 = runBurst();
        check(seen2.size() == seen.size(), "second burst delivers the same number of samples");
        float[] after2 = read(T0 + 30_000_000_000L);
        check(after2[0] == held[0] && after2[1] == held[1], "held pose restored after burst");
        boolean moved = false;
        for (Obs o : seen2) if (o.s[0] != held[0] || o.s[1] != held[1]) moved = true;
        check(moved, "burst moves the pose around a held tilt");
        TiltControl.setPose(0f, 0f);

        // ---- the public trigger: runs, then a second shake works again
        boolean first = ShakeControl.shake();
        check(first, "shake() with Tilt Control on starts a burst");
        joinShakeThreads();
        float[] afterFirst = read(System.nanoTime());
        check(afterFirst[0] == 0f && afterFirst[1] == 0f, "real shake() completes back at rest");
        boolean second = ShakeControl.shake();
        check(second, "a second shake after the first completes starts again");
        joinShakeThreads();
        float[] afterSecond = read(System.nanoTime());
        check(afterSecond[0] == 0f && afterSecond[1] == 0f, "second real shake() also ends at rest");

        setEnabledFlag(false);

        if (failures > 0) {
            System.err.println("ShakeControlContractTest FAILED (" + failures + " of " + checks + ")");
            System.exit(1);
        }
        System.out.println("ShakeControlContractTest OK (" + checks + " checks)");
    }
}
