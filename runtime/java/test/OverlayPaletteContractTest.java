package com.macapk.loader;

import com.macapk.loader.controls.AimControl;
import com.macapk.loader.controls.GamepadMapping;
import com.macapk.loader.controls.JoystickControl;
import com.macapk.loader.controls.TapControls;
import com.macapk.loader.controls.GamepadProfile;
import com.macapk.loader.controls.ShakeControl;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

import org.json.JSONObject;

/**
 * Contract test for the P3-OVERLAY-PALETTE editor save: JSON in the v2 shape the
 * palette emits for every control type parses, keeps geometry + key, reloads the
 * active profile without a restart, and bad input never clobbers a stored file.
 */
public final class OverlayPaletteContractTest {
    private static int checks, failures;

    private static void check(boolean ok, String what) {
        checks++;
        if (!ok) { failures++; System.out.println("FAIL " + what); }
    }

    private static boolean near(double a, double b) { return Math.abs(a - b) < 1e-6; }

    private static String doc(String name, String controlsCsv, String gamepad) {
        return "{\"name\":\"" + name + "\",\"version\":2,\"bindings\":[],\"controls\":[" + controlsCsv + "]"
            + (gamepad == null ? "" : ",\"gamepad\":" + gamepad) + "}";
    }

    private static void activate(KeyBindProfiles.Profile p) {
        try {
            KeyBindProfiles.setActive(p);
        } catch (UnsatisfiedLinkError e) {
            // NativeLog is native and absent on a bare host JVM; the profile is
            // assigned before the log call.
        }
    }

    public static void main(String[] args) throws Exception {
        File home = Files.createTempDirectory("ovl-pal-home").toFile();
        System.setProperty("user.home", home.getAbsolutePath());
        File dir = new File(home, "Library/Application Support/Droidmac/keybinds");

        // 1. every palette control type parses; geometry and key survive.
        String all = "{\"type\":\"tap\",\"x\":0.25,\"y\":0.75,\"key\":29,\"size\":0.08,\"opacity\":1},"
            + "{\"type\":\"joystick\",\"cx\":0.2,\"cy\":0.7,\"radius\":0.12,\"up\":51,\"down\":47,\"left\":29,\"right\":32,\"size\":0.12,\"opacity\":1},"
            + "{\"type\":\"skillcast\",\"x\":0.8,\"y\":0.6,\"maxDrag\":0.15,\"key\":30,\"size\":0.15,\"opacity\":1},"
            + "{\"type\":\"aim\",\"sensitivity\":1.5,\"key\":31,\"size\":0.08,\"opacity\":1},"
            + "{\"type\":\"shake\",\"key\":44,\"opacity\":1},"
            + "{\"type\":\"macro\",\"key\":45,\"opacity\":1}";
        check(KeyBindProfiles.saveFromEditor(doc("All", all, null)), "palette JSON with every control type is accepted");
        KeyBindProfiles.Profile p = KeyBindProfiles.load("All");
        check(p != null && p.version == 2 && p.controls.size() == 6, "all six control types survive load as v2");
        if (p != null && p.controls.size() == 6) {
            JSONObject tap = p.controls.get(0), joy = p.controls.get(1), skill = p.controls.get(2),
                aim = p.controls.get(3), shake = p.controls.get(4), macro = p.controls.get(5);
            check("tap".equals(tap.optString("type")) && near(tap.optDouble("x"), 0.25)
                && near(tap.optDouble("y"), 0.75) && tap.optInt("key") == 29 && near(tap.optDouble("size"), 0.08),
                "tap x/y/size/key round-trip");
            check(near(joy.optDouble("cx"), 0.2) && near(joy.optDouble("cy"), 0.7) && near(joy.optDouble("radius"), 0.12)
                && joy.optInt("up") == 51 && joy.optInt("down") == 47 && joy.optInt("left") == 29 && joy.optInt("right") == 32,
                "joystick center/radius/wasd keys round-trip");
            check(near(skill.optDouble("x"), 0.8) && near(skill.optDouble("y"), 0.6)
                && near(skill.optDouble("maxDrag"), 0.15) && skill.optInt("key") == 30, "skillcast geometry + key round-trip");
            check(near(aim.optDouble("sensitivity"), 1.5) && aim.optInt("key") == 31, "aim sensitivity + toggle key round-trip");
            check(ShakeControl.keyOf(shake) == 44, "shake key round-trips through ShakeControl.keyOf");
            check("macro".equals(macro.optString("type")) && macro.optInt("key") == 45, "macro type + key round-trip");
        }

        // 2. active profile: reload listener fires, bindings swap, no restart.
        final List<String> saved = new ArrayList<>();
        KeyBindProfiles.ReloadListener rl = new KeyBindProfiles.ReloadListener() {
            @Override public void onProfileSaved(String n) { saved.add(n); }
        };
        KeyBindProfiles.addReloadListener(rl);
        check(KeyBindProfiles.saveFromEditor(doc("Live", "{\"type\":\"shake\",\"key\":44}", null)), "Live saved");
        KeyBindProfiles.Profile live = KeyBindProfiles.load("Live");
        activate(live);
        saved.clear();
        check(KeyBindProfiles.saveFromEditor(doc("Live", "{\"type\":\"shake\",\"key\":46}", null)), "active profile re-saved");
        check(saved.contains("Live"), "saving the active profile fires the reload listener");
        KeyBindProfiles.Profile now = KeyBindProfiles.active();
        check(now != null && now != live && "Live".equals(KeyBindProfiles.activeName())
            && now.controls.size() == 1 && ShakeControl.keyOf(now.controls.get(0)) == 46,
            "active profile now holds the new bindings");

        // 2b. non-active profile save leaves the active one alone.
        KeyBindProfiles.Profile before = KeyBindProfiles.active();
        check(KeyBindProfiles.saveFromEditor(doc("Other", "{\"type\":\"shake\",\"key\":50}", null)), "non-active profile saved");
        check(KeyBindProfiles.active() == before && "Live".equals(KeyBindProfiles.activeName()),
            "saving a non-active profile does not swap the active one");
        KeyBindProfiles.removeReloadListener(rl);

        // 3. gamepad section survives save -> parse and builds a mapping.
        String gp = "{\"buttons\":{\"a\":0},\"leftStick\":1,\"rightStick\":{\"pxPerSec\":500}}";
        String gpCtl = "{\"type\":\"tap\",\"x\":0.5,\"y\":0.5,\"key\":29},"
            + "{\"type\":\"joystick\",\"cx\":0.2,\"cy\":0.7,\"radius\":0.1,\"up\":51,\"down\":47,\"left\":29,\"right\":32}";
        check(KeyBindProfiles.saveFromEditor(doc("Pad", gpCtl, gp)), "profile with gamepad section saved");
        KeyBindProfiles.Profile pad = KeyBindProfiles.load("Pad");
        check(pad != null && pad.gamepad() != null && pad.gamepad().optJSONObject("buttons") != null
            && pad.gamepad().optJSONObject("buttons").optInt("a", -1) == 0 && pad.gamepad().optInt("leftStick", -1) == 1,
            "gamepad section survives save -> parse");
        GamepadMapping m = null;
        if (pad != null && pad.controls.size() == 2) {
            VirtualTouchArbiter arb = new VirtualTouchArbiter(8);
            Map<Integer, TapControls> taps = new HashMap<>();
            taps.put(0, TapControls.fromJson(pad.controls.get(0), arb, 1000, 500, 1));
            Map<Integer, JoystickControl> sticks = new HashMap<>();
            sticks.put(1, JoystickControl.fromJson(pad.controls.get(1), arb, 1000, 500, 2));
            Map<Integer, JSONObject> json = new HashMap<>();
            json.put(0, pad.controls.get(0));
            json.put(1, pad.controls.get(1));
            m = GamepadProfile.build(pad.gamepad(), taps, sticks, json, new AimControl(arb, 1000f, 500f, 1f));
        }
        check(m != null && m.consumesButton("a") && m.consumesLeftStick() && m.consumesRightStick(),
            "GamepadProfile builds a mapping from the saved section");
        KeyBindProfiles.Profile plain = KeyBindProfiles.load("All");
        check(plain != null && plain.gamepad() == null
            && GamepadProfile.build(plain.gamepad(), new HashMap<Integer, TapControls>(),
                new HashMap<Integer, JoystickControl>(), new HashMap<Integer, JSONObject>(), null) == null,
            "profile without gamepad section yields no mapping");

        // 4. edge inputs.
        check(KeyBindProfiles.saveFromEditor(doc("Empty", "", null)), "empty control list saves");
        KeyBindProfiles.Profile empty = KeyBindProfiles.load("Empty");
        check(empty != null && empty.version == 2 && empty.controls.isEmpty(), "empty profile loads as valid v2");
        check(KeyBindProfiles.saveFromEditor(doc("NoKey", "{\"type\":\"tap\",\"x\":0.3,\"y\":0.4,\"size\":0.08}", null)),
            "control with no key saves");
        KeyBindProfiles.Profile nokey = KeyBindProfiles.load("NoKey");
        check(nokey != null && nokey.controls.size() == 1 && near(nokey.controls.get(0).optDouble("x"), 0.3)
            && near(nokey.controls.get(0).optDouble("y"), 0.4), "keyless control keeps its geometry");

        File f = new File(dir, "Live.json");
        String bytes = new String(Files.readAllBytes(f.toPath()), StandardCharsets.UTF_8);
        check(!KeyBindProfiles.saveFromEditor("{not json"), "malformed editor JSON is rejected");
        check(!KeyBindProfiles.saveFromEditor(null), "null editor JSON is rejected");
        check(bytes.equals(new String(Files.readAllBytes(f.toPath()), StandardCharsets.UTF_8))
            && KeyBindProfiles.load("Live") != null, "rejected save leaves the stored file untouched");

        if (failures == 0) {
            System.out.println("OverlayPaletteContractTest OK (" + checks + " checks)");
            System.exit(0);
        }
        System.out.println(failures + " FAILURE(S) of " + checks);
        System.exit(1);
    }
}
