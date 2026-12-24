import com.macapk.loader.TiltControl;
import com.macapk.loader.controls.ShakeControl;

import java.lang.reflect.Field;
import java.util.ArrayList;
import java.util.List;

/** Host gate for P3-SHAKE: the burst reaches the sensor listener through
 *  TiltControl.pushSample, the same state SensorManager samples. Plain main;
 *  nonzero exit on failure. */
public class ShakeControlTest {
    static int failures;

    static void check(boolean ok, String what) {
        if (!ok) { failures++; System.err.println("FAIL: " + what); }
    }

    public static void main(String[] args) throws Exception {
        // Enabling through setEnabled would hit NativeLog (JNI); flip the flag only.
        Field f = TiltControl.class.getDeclaredField("sEnabled");
        f.setAccessible(true);
        f.setBoolean(null, true);

        ShakeControl.Sample[] burst = ShakeControl.burst();
        int expected = (ShakeControl.DURATION_MS + ShakeControl.INTERVAL_MS - 1)
            / ShakeControl.INTERVAL_MS + 1;
        check(burst.length == expected, "sample count " + burst.length + " != " + expected);
        check(burst[0].tMs == 0, "first sample at t=0");
        check(burst[burst.length - 1].tMs == ShakeControl.DURATION_MS, "last sample at DURATION_MS");

        float peakRoll = 0, peakPitch = 0, firstHalf = 0, secondHalf = 0;
        for (int i = 0; i < burst.length; i++) {
            if (i > 0) check(burst[i].tMs > burst[i - 1].tMs, "times strictly increase at " + i);
            float r = Math.abs(burst[i].roll), p = Math.abs(burst[i].pitch);
            peakRoll = Math.max(peakRoll, r);
            peakPitch = Math.max(peakPitch, p);
            if (burst[i].tMs < ShakeControl.DURATION_MS / 2) firstHalf = Math.max(firstHalf, r);
            else secondHalf = Math.max(secondHalf, r);
        }
        check(peakRoll > 0.5f * ShakeControl.PEAK_ROLL_DEG && peakRoll <= TiltControl.MAX_TILT_DEG,
            "roll envelope peak " + peakRoll);
        check(peakPitch > 0f && peakPitch < peakRoll, "pitch smaller than roll: " + peakPitch);
        check(secondHalf < firstHalf, "envelope decays: " + firstHalf + " -> " + secondHalf);
        check(burst[burst.length - 1].roll == 0f && burst[burst.length - 1].pitch == 0f,
            "burst ends at rest");

        // Fake sensor listener: samples TiltControl after every push, like the timer.
        List<float[]> seen = new ArrayList<>();
        List<Long> sleeps = new ArrayList<>();
        ShakeControl.Sink tilt = ShakeControl.tiltSink();
        ShakeControl.play((dr, dp, nanos) -> {
            tilt.push(dr, dp, nanos);
            float[] out = new float[4];
            TiltControl.sample(nanos, out);
            seen.add(out);
        }, sleeps::add);

        check(seen.size() == burst.length, "listener saw " + seen.size() + " of " + burst.length);
        long slept = 0;
        for (long s : sleeps) slept += s;
        check(slept == ShakeControl.DURATION_MS, "paced over " + slept + " ms");
        boolean rateSeen = false;
        for (int i = 0; i < seen.size() && i < burst.length; i++) {
            check(Math.abs(seen.get(i)[0] - burst[i].roll) < 1e-4f, "roll at " + i + " = " + seen.get(i)[0]);
            check(Math.abs(seen.get(i)[1] - burst[i].pitch) < 1e-4f, "pitch at " + i + " = " + seen.get(i)[1]);
            if (i > 0 && seen.get(i)[2] != 0f) rateSeen = true;
        }
        check(rateSeen, "gyro rate reported during the burst");
        float[] end = seen.get(seen.size() - 1);
        check(end[0] == 0f && end[1] == 0f, "listener sees rest after the burst");

        // Disabled: shake() is a no-op and pushSample leaves the pose alone.
        f.setBoolean(null, false);
        check(!ShakeControl.shake(), "shake() false while Tilt Control is off");
        TiltControl.pushSample(20f, 20f, System.nanoTime());
        float[] out = new float[4];
        TiltControl.sample(System.nanoTime(), out);
        check(out[0] == 0f && out[1] == 0f, "pushSample ignored while off");

        if (failures > 0) { System.err.println(failures + " failure(s)"); System.exit(1); }
        System.out.println("ShakeControlTest OK: " + burst.length + " samples reached the listener");
    }
}
