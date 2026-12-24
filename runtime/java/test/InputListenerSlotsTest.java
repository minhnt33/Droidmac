package com.macapk.loader;

import java.util.HashMap;
import java.util.Map;

/** Pointer capture's mouserel listener and the gamepad pad listener use separate slots. */
public final class InputListenerSlotsTest {
    private static int failures, checks;

    private static void check(boolean ok, String what) {
        checks++;
        if (!ok) { failures++; System.out.println("FAIL " + what); }
    }

    public static void main(String[] args) {
        final int[] mouse = {0}, padOnCapture = {0}, pad = {0};
        VirtualTouchArbiter.setInputListener(new VirtualTouchArbiter.InputListener() {
            @Override public void onMouseRel(float dx, float dy) { mouse[0]++; }
            @Override public void onPad(Map<String, Float> s) { padOnCapture[0]++; }
        });
        VirtualTouchArbiter.setPadListener(new VirtualTouchArbiter.InputListener() {
            @Override public void onMouseRel(float dx, float dy) { }
            @Override public void onPad(Map<String, Float> s) { pad[0]++; }
        });
        Map<String, Float> st = new HashMap<>();
        st.put("a", 1f);
        check(VirtualTouchArbiter.injectMouseRel(1f, 2f), "mouserel delivered with both installed");
        check(mouse[0] == 1, "capture listener still receives mouserel after pad listener installed");
        check(VirtualTouchArbiter.injectPad(st), "pad delivered");
        check(pad[0] == 1 && padOnCapture[0] == 0, "pad goes to the pad slot, not capture");
        VirtualTouchArbiter.setPadListener(null);
        check(VirtualTouchArbiter.injectMouseRel(1f, 2f) && mouse[0] == 2, "removing the pad listener leaves capture's listener");
        VirtualTouchArbiter.setInputListener(null);
        check(!VirtualTouchArbiter.injectMouseRel(1f, 2f), "no listener: mouserel not delivered");
        System.out.println(failures == 0
                ? "InputListenerSlotsTest OK (" + checks + " checks)"
                : "InputListenerSlotsTest FAILED " + failures + "/" + checks);
        if (failures != 0) System.exit(1);
    }
}
