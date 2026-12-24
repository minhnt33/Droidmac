// P3-CAPTURE / AC-24 contract test, written from Android's View pointer-capture
// semantics (requestPointerCapture / releasePointerCapture / hasPointerCapture /
// onPointerCaptureChange / onCapturedPointerEvent) and the VirtualTouchArbiter
// input-listener seam (`mouserel` inject). No native side: the capture host seam
// swallows native on/off requests.
package com.macapk.loader;

import android.view.MotionEvent;
import android.view.View;
import android.view.InputDevice;

public class PointerCaptureContractTest {
    static int checks = 0;
    static int failures = 0;

    static void check(boolean ok, String name) {
        checks++;
        if (!ok) { failures++; System.out.println("FAIL: " + name); }
    }

    static class Probe extends View {
        int changes = 0;
        int trueChanges = 0;
        int falseChanges = 0;
        int events = 0;
        int source = -1;
        float dx = Float.NaN, dy = Float.NaN;

        Probe() { super(null); }

        @Override public void onPointerCaptureChange(boolean has) {
            changes++;
            if (has) trueChanges++; else falseChanges++;
        }

        @Override public boolean onCapturedPointerEvent(MotionEvent e) {
            events++;
            source = e.getSource();
            dx = e.getAxisValue(MotionEvent.AXIS_RELATIVE_X);
            dy = e.getAxisValue(MotionEvent.AXIS_RELATIVE_Y);
            return true;
        }
    }

    public static void main(String[] args) throws Exception {
        View.macapkSetCaptureHost(on -> { });
        try {
            // request -> hasPointerCapture + change(true)
            Probe a = new Probe();
            check(!a.hasPointerCapture(), "fresh view has no capture");
            a.requestPointerCapture();
            check(a.hasPointerCapture(), "request -> hasPointerCapture true");
            check(a.trueChanges == 1 && a.falseChanges == 0, "request -> exactly one change(true)");

            // captured relative motion via the mouserel inject seam
            VirtualTouchArbiter.injectMouseRel(3.5f, -2f);
            check(a.events == 1, "mouserel reaches onCapturedPointerEvent once");
            check(a.source == InputDevice.SOURCE_MOUSE_RELATIVE, "captured event source is SOURCE_MOUSE_RELATIVE");
            check(a.dx == 3.5f && a.dy == -2f, "captured event carries dx/dy");

            // second view steals capture
            Probe b = new Probe();
            b.requestPointerCapture();
            check(b.hasPointerCapture() && !a.hasPointerCapture(), "second request steals capture");
            check(a.falseChanges == 1, "previous owner gets change(false) on steal");
            check(b.trueChanges == 1, "new owner gets change(true) on steal");
            int aEvents = a.events;
            VirtualTouchArbiter.injectMouseRel(1f, 1f);
            check(b.events == 1 && a.events == aEvents, "motion goes to the new owner only");

            // release -> false + change(false)
            b.releasePointerCapture();
            check(!b.hasPointerCapture(), "release -> hasPointerCapture false");
            check(b.falseChanges == 1, "release -> exactly one change(false)");

            // release when not captured is a no-op
            int bChanges = b.changes;
            b.releasePointerCapture();
            check(b.changes == bChanges, "release when not captured fires no callback");
            int aChanges = a.changes;
            a.releasePointerCapture();
            check(a.changes == aChanges && !a.hasPointerCapture(), "release by non-owner is a no-op");

            // no captured event when nothing is captured
            int bEvents = b.events;
            VirtualTouchArbiter.injectMouseRel(9f, 9f);
            check(b.events == bEvents && a.events == aEvents, "no captured event delivered when not captured");
            check(!b.dispatchCapturedPointerEvent(MotionEvent.obtain(0, 0, MotionEvent.ACTION_MOVE, 0f, 0f, 0)),
                    "dispatchCapturedPointerEvent on non-owner returns false");

            // native-initiated release syncs Java state
            Probe c = new Probe();
            c.requestPointerCapture();
            View.macapkNativeReleased();
            check(!c.hasPointerCapture(), "native release -> hasPointerCapture false");
            check(c.falseChanges == 1, "native release -> change(false) once");
            int cEvents = c.events;
            VirtualTouchArbiter.injectMouseRel(2f, 2f);
            check(c.events == cEvents, "no captured events after native release");
        } finally {
            View.macapkSetCaptureHost(null);
        }

        if (failures > 0) {
            System.out.println("PointerCaptureContractTest FAILED (" + failures + " of " + checks + ")");
            System.exit(1);
        }
        System.out.println("PointerCaptureContractTest OK (" + checks + " checks)");
    }
}
