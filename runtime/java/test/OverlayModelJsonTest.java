package com.macapk.loader;

import com.macapk.loader.controls.AimControl;
import com.macapk.loader.controls.GamepadMapping;
import com.macapk.loader.controls.GamepadProfile;
import com.macapk.loader.controls.JoystickControl;
import com.macapk.loader.controls.ShakeControl;
import com.macapk.loader.controls.SkillCastControl;
import com.macapk.loader.controls.TapControls;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.util.HashMap;
import java.util.Map;

import org.json.JSONObject;

/** Reads the C++ serializer's output (stdin, one profile per line) through the v2 parser and controls. */
public final class OverlayModelJsonTest {
    private static void check(boolean ok, String what) {
        if (!ok) throw new AssertionError(what);
    }

    public static void main(String[] args) throws Exception {
        BufferedReader in = new BufferedReader(new InputStreamReader(System.in));
        KeyBindProfiles.Profile p = KeyBindProfiles.parse(in.readLine(), "x");
        check(p.version == 2 && "Palette \"Test\"".equals(p.name) && "com.example.game".equals(p.packageName), "header");
        check(p.bindings.size() == 1 && p.bindings.get(0).keyCode == 22, "v1 bindings carried through");
        check(p.controls.size() == 7, "7 controls, got " + p.controls.size());
        VirtualTouchArbiter a = new VirtualTouchArbiter(8);
        Map<Integer, TapControls> taps = new HashMap<>();
        Map<Integer, JoystickControl> sticks = new HashMap<>();
        Map<Integer, JSONObject> json = new HashMap<>();
        for (int i = 0; i < p.controls.size(); i++) json.put(i, p.controls.get(i));
        TapControls t = TapControls.fromJson(p.controls.get(0), a, 1000, 500, 1);
        TapControls tb = TapControls.fromJson(p.controls.get(1), a, 1000, 500, 2);
        check(t != null && t.handles(34), "tap parsed");
        check(tb != null && tb.handles(35), "turbo parsed");
        JoystickControl j = JoystickControl.fromJson(p.controls.get(2), a, 1000, 500, 3);
        check(j != null && j.handles(51) && j.handles(32), "joystick keys parsed");
        check(SkillCastControl.fromJson(p.controls.get(3), a, 1000, 500, 4).handles(45), "skillcast parsed");
        check(ShakeControl.keyOf(p.controls.get(5)) == 44, "shake key parsed");
        check("macro".equals(p.controls.get(6).optString("type")), "macro placeholder kept");
        taps.put(0, t); taps.put(1, tb); sticks.put(2, j);
        GamepadMapping m = GamepadProfile.build(p.gamepad(), taps, sticks, json, new AimControl(a, 1000f, 500f, 1f));
        check(m != null && m.consumesButton("a") && m.consumesButton("x") && m.consumesLeftStick()
            && m.consumesRightStick(), "gamepad section builds a full mapping");
        KeyBindProfiles.Profile e = KeyBindProfiles.parse(in.readLine(), "x");
        check(e.version == 2 && e.controls.isEmpty() && e.packageName == null && e.gamepad() == null, "empty profile");
        System.out.println("OverlayModelJsonTest OK");
    }
}
