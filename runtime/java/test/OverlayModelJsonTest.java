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
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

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
        MacroPlayer.Macro mac = MacroPlayer.fromControlJson(p.controls.get(6));
        check(mac != null && mac.loops == 3 && mac.speed == 1.5 && mac.bindKey == 41 && mac.name.equals("farm")
            && mac.events.size() == 2 && mac.events.get(1).atMs == 80, "editor-recorded macro round-trips to a playable Macro");
        List<String> played = new ArrayList<>();
        CountDownLatch done = new CountDownLatch(1);
        check(MacroPlayer.play(mac, played::add, ms -> { }, done::countDown), "profile macro plays");
        check(done.await(10, TimeUnit.SECONDS) && played.size() == 6, "plays loops times, got " + played.size());
        taps.put(0, t); taps.put(1, tb); sticks.put(2, j);
        GamepadMapping m = GamepadProfile.build(p.gamepad(), taps, sticks, json, new AimControl(a, 1000f, 500f, 1f));
        check(m != null && m.consumesButton("a") && m.consumesButton("x") && m.consumesLeftStick()
            && m.consumesRightStick(), "gamepad section builds a full mapping");
        KeyBindProfiles.Profile e = KeyBindProfiles.parse(in.readLine(), "x");
        check(e.version == 2 && e.controls.isEmpty() && e.packageName == null && e.gamepad() == null, "empty profile");
        KeyBindProfiles.Profile rt = KeyBindProfiles.parse(in.readLine(), "x");
        JSONObject r1 = rt.controls.get(0), r2 = rt.controls.get(1), r3 = rt.controls.get(2);
        check(r1.optDouble("x") == 0.1 && r1.optInt("pressMs") == 120 && "btn-a".equals(r1.optString("id"))
            && r1.optJSONObject("nested") != null && r1.optJSONObject("nested").optJSONArray("a").length() == 3
            && "v,\"q\"".equals(r1.optString("future")), "tap keeps pressMs/id/nested/future, edit applied");
        check(r2.optInt("walkKey") == 59 && r2.optDouble("walkScale") == 0.4 && r2.optInt("smoothTicks") == 6
            && r2.optInt("up") == 51, "joystick keeps walkKey/walkScale/smoothTicks");
        check("m-1".equals(r3.optString("id")) && r3.optInt("key") == 41 && r3.has("events"), "macro keeps id");
        check(r1.length() == new JSONObject(r1.toString()).length(), "no duplicate keys written");
        System.out.println("OverlayModelJsonTest OK");
    }
}
