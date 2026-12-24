package com.macapk.loader.controls;

import java.util.Iterator;
import java.util.Map;

import org.json.JSONObject;

/**
 * Builds a {@link GamepadMapping} from a profile's v2 {@code gamepad} section.
 *
 * <pre>
 * "gamepad": {
 *   "buttons":    {"a": 2, "x": 3},          // button name -> index into "controls" (a tap-style control)
 *   "leftStick":  4,                         // index of a joystick control
 *   "rightStick": {"pxPerSec": 600}          // right stick aims (the dispatcher's aim control)
 * }
 * </pre>
 *
 * Entries that point at a missing or wrong-typed control are skipped, so one bad
 * reference cannot take the rest of the mapping down.
 */
public final class GamepadProfile {
    private GamepadProfile() {}

    public static GamepadMapping build(JSONObject section,
                                       Map<Integer, TapControls> taps,
                                       Map<Integer, JoystickControl> sticks,
                                       Map<Integer, JSONObject> controlJson,
                                       AimControl aim) {
        if (section == null) return null;
        GamepadMapping m = new GamepadMapping();
        JSONObject buttons = section.optJSONObject("buttons");
        for (Iterator<String> it = buttons == null ? null : buttons.keys(); it != null && it.hasNext(); ) {
            String name = it.next();
            TapControls tap = taps.get(buttons.optInt(name, -1));
            JSONObject cj = controlJson.get(buttons.optInt(name, -1));
            if (tap == null || cj == null || !GamepadMapping.isButtonName(name.toLowerCase(java.util.Locale.ROOT))) continue;
            m.mapButton(name, tap, cj.optInt("key", 0));
        }
        int stickIdx = section.optInt("leftStick", -1);
        JoystickControl stick = sticks.get(stickIdx);
        JSONObject sj = controlJson.get(stickIdx);
        if (stick != null && sj != null) {
            m.mapLeftStick(stick, sj.optInt("up", 0), sj.optInt("down", 0),
                sj.optInt("left", 0), sj.optInt("right", 0));
        }
        JSONObject right = section.optJSONObject("rightStick");
        if (right != null && aim != null) {
            float px = (float) right.optDouble("pxPerSec", GamepadMapping.DEFAULT_AIM_PX_PER_SEC);
            if (px > 0f && !Float.isInfinite(px)) m.mapRightStick(aim, px);
        }
        return m.isEmpty() ? null : m;
    }
}
