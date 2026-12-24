package test;

import android.view.MotionEvent;
import android.view.View;
import com.macapk.loader.VirtualTouchArbiter;

/** Host gate for P3-CAPTURE: the `mouserel` seam reaches onCapturedPointerEvent of the captured view. */
public class PointerCaptureTest {
    static int failures;

    static void check(boolean ok, String what) {
        System.out.println((ok ? "PASS " : "FAIL ") + what);
        if (!ok) failures++;
    }

    static class CapView extends View {
        float dx, dy;
        int events;
        boolean lastChange;
        int changes;
        CapView() { super((android.content.Context) null); }
        @Override public boolean onCapturedPointerEvent(MotionEvent e) {
            events++;
            dx += e.getAxisValue(MotionEvent.AXIS_RELATIVE_X);
            dy += e.getAxisValue(MotionEvent.AXIS_RELATIVE_Y);
            return true;
        }
        @Override public void onPointerCaptureChange(boolean has) { lastChange = has; changes++; }
    }

    public static void main(String[] args) throws Exception {
        final int[] native_calls = new int[2];
        View.macapkSetCaptureHost(on -> native_calls[on ? 1 : 0]++);
        CapView v = new CapView();

        check(!v.hasPointerCapture(), "no capture before request");
        check(!VirtualTouchArbiter.injectMouseRel(1f, 1f), "mouserel without capture has no listener");

        v.requestPointerCapture();
        check(v.hasPointerCapture() && v.lastChange && native_calls[1] == 1, "request engages capture and native side");
        check(VirtualTouchArbiter.injectMouseRel(3f, -2f), "mouserel reaches a listener while captured");
        check(v.events == 1 && v.dx == 3f && v.dy == -2f, "onCapturedPointerEvent got relative deltas");

        v.releasePointerCapture();
        check(!v.hasPointerCapture() && !v.lastChange && native_calls[0] == 1, "release ends capture and native side");
        check(!VirtualTouchArbiter.injectMouseRel(1f, 1f), "listener removed after release");

        v.requestPointerCapture();
        View.macapkNativeReleased();
        check(!v.hasPointerCapture() && !v.lastChange && native_calls[0] == 1,
                "native-initiated release syncs Java without calling native again");
        v.releasePointerCapture();
        check(v.changes == 4, "releasePointerCapture without capture is a no-op");

        System.exit(failures == 0 ? 0 : 1);
    }
}
