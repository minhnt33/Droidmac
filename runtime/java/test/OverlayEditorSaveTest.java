package com.macapk.loader;

import com.macapk.loader.controls.AimControl;
import com.macapk.loader.controls.GamepadMapping;
import com.macapk.loader.controls.GamepadProfile;
import com.macapk.loader.controls.JoystickControl;
import com.macapk.loader.controls.ShakeControl;
import com.macapk.loader.controls.TapControls;

import java.nio.file.Files;
import java.util.HashMap;
import java.util.Map;

import org.json.JSONObject;

/** Editor-saved v2 JSON parses, reloads the active profile, and round-trips shake + gamepad. */
public final class OverlayEditorSaveTest {
    private static void check(boolean ok, String what) {
        if (!ok) throw new AssertionError(what);
    }

    private static String editorJson(int shakeKey) {
        return "{\"name\":\"Edit\",\"version\":2,\"bindings\":[],\"controls\":["
            + "{\"type\":\"tap\",\"x\":0.5,\"y\":0.5,\"key\":29},"
            + "{\"type\":\"joystick\",\"cx\":0.2,\"cy\":0.7,\"radius\":0.1,\"up\":51,\"down\":47,\"left\":29,\"right\":32},"
            + "{\"type\":\"shake\",\"key\":" + shakeKey + "}],"
            + "\"gamepad\":{\"buttons\":{\"a\":0},\"leftStick\":1,\"rightStick\":{\"pxPerSec\":500}}}";
    }

    public static void main(String[] args) throws Exception {
        System.setProperty("user.home", Files.createTempDirectory("ovl-home").toFile().getAbsolutePath());
        final String[] seen = new String[1];
        KeyBindProfiles.addActiveListener(p -> seen[0] = p == null ? null : p.controls.get(2).optString("key"));

        check(KeyBindProfiles.saveFromEditor(editorJson(44)), "editor save accepted");
        KeyBindProfiles.Profile p = KeyBindProfiles.load("Edit");
        check(p != null && p.version == 2 && p.controls.size() == 3, "saved file parses as v2");
        check(ShakeControl.keyOf(p.controls.get(2)) == 44, "shake key round-trips");
        check(p.gamepad() != null && p.gamepad().optJSONObject("buttons").optInt("a") == 0, "gamepad section round-trips");

        KeyBindProfiles.setActive(p);
        check("44".equals(seen[0]), "activation notifies listeners");
        check(KeyBindProfiles.saveFromEditor(editorJson(45)), "re-save of the active profile");
        check(KeyBindProfiles.active() != p && ShakeControl.keyOf(KeyBindProfiles.active().controls.get(2)) == 45
            && "45".equals(seen[0]), "reload swaps the active profile's bindings");
        check(!KeyBindProfiles.saveFromEditor("{not json") && !KeyBindProfiles.saveFromEditor(null), "bad input rejected");

        VirtualTouchArbiter a = new VirtualTouchArbiter(8);
        JSONObject tapJson = p.controls.get(0), stickJson = p.controls.get(1);
        TapControls tap = TapControls.fromJson(tapJson, a, 1000, 500, 1);
        JoystickControl stick = JoystickControl.fromJson(stickJson, a, 1000, 500, 2);
        Map<Integer, TapControls> taps = new HashMap<>(); taps.put(0, tap);
        Map<Integer, JoystickControl> sticks = new HashMap<>(); sticks.put(1, stick);
        Map<Integer, JSONObject> json = new HashMap<>(); json.put(0, tapJson); json.put(1, stickJson);
        GamepadMapping m = GamepadProfile.build(p.gamepad(), taps, sticks, json, new AimControl(a, 1000f, 500f, 1f));
        check(m != null && m.consumesButton("a") && m.consumesLeftStick() && m.consumesRightStick(), "gamepad mapping built");
        check(GamepadProfile.build(null, taps, sticks, json, null) == null, "no section, no mapping");
        System.out.println("OverlayEditorSaveTest OK");
    }
}
