// Overlay editor model + v2 profile serializer (P3-OVERLAY-PALETTE, AC-27).
//
// Header-only and free of AppKit so a host test can run it
// (runtime/test/overlay_palette/run.sh). The serializer's output is what
// KeyBindProfiles.saveFromEditor parses, so the JSON keys here are the v2 schema
// the Java control classes read (TapControls/JoystickControl/SkillCastControl
// .fromJson, ShakeControl.keyOf, GamepadProfile.build).
#pragma once

#include <cmath>
#include <cstdio>
#include <string>
#include <vector>

namespace macapk::overlay {

enum class ControlType { Tap, Joystick, SkillCast, Aim, Shake, Macro };

inline const char* TypeName(ControlType t) {
    switch (t) {
        case ControlType::Tap: return "tap";
        case ControlType::Joystick: return "joystick";
        case ControlType::SkillCast: return "skillcast";
        case ControlType::Aim: return "aim";
        case ControlType::Shake: return "shake";
        case ControlType::Macro: return "macro";
    }
    return "tap";
}

// Positions are fractions of the surface (x right, y down); size is a fraction
// of the surface's shorter side (joystick radius / skill-cast max drag).
struct EditorControl {
    ControlType type = ControlType::Tap;
    double x = 0.5, y = 0.5;
    double size = 0.08;
    int key = 0;                      // tap / skillcast / aim toggle / shake / macro
    int up = 0, down = 0, left = 0, right = 0;  // joystick
    double opacity = 1.0;
    double sensitivity = 1.0;         // aim
    double turboHz = 0;               // tap: > 0 writes a turbo control
    std::string gamepad;              // tap: button name; joystick: "left"; aim: "right"
    double aimPxPerSec = 600;         // aim, when bound to the right stick
    int macroLoops = 1;               // macro: play count, 0 = until stopped
    double macroSpeed = 1.0;          // macro: playback speed multiplier
    std::string macroName = "macro";
    // macro: the recorded events as MacroPlayer.uiStopRecording's JSON array,
    // `[[ms,"line"],...]`, embedded verbatim in the profile.
    std::string macroEvents = "[]";
    // A control type this editor does not model (hold, swipe, a future type),
    // kept as its original JSON so an editor save does not drop it.
    std::string raw;
    // The members of the control's stored JSON object that the editor does not
    // model (pressMs, walkKey, walkScale, smoothTicks, id, a future field), as
    // `"k":v,"k2":v2`. Save writes them back so editing never resets them.
    std::string extra;
};

// The JSON keys ControlJson writes for `t`; everything else in a stored control
// belongs in EditorControl::extra.
inline std::vector<std::string> ModeledKeys(ControlType t) {
    switch (t) {
        case ControlType::Tap: return {"type", "x", "y", "key", "hz", "size", "opacity"};
        case ControlType::Joystick:
            return {"type", "cx", "cy", "radius", "up", "down", "left", "right", "size", "opacity"};
        case ControlType::SkillCast: return {"type", "x", "y", "maxDrag", "key", "size", "opacity"};
        case ControlType::Aim: return {"type", "sensitivity", "key", "size", "opacity"};
        case ControlType::Shake: return {"type", "key", "opacity"};
        case ControlType::Macro: return {"type", "key", "name", "loops", "speed", "events", "opacity"};
    }
    return {"type"};
}

// The top-level members of the JSON object `obj` whose key is not in `modeled`,
// joined with commas and otherwise verbatim. Empty for a non-object or malformed
// input, which drops the extras rather than writing broken JSON.
inline std::string ExtraMembers(const std::string& obj, const std::vector<std::string>& modeled) {
    size_t i = 0;
    const size_t n = obj.size();
    auto ws = [&] { while (i < n && (obj[i] == ' ' || obj[i] == '\n' || obj[i] == '\t' || obj[i] == '\r')) i++; };
    auto str = [&](std::string* body) {
        const size_t s = ++i;
        while (i < n && obj[i] != '"') i += (obj[i] == '\\') ? 2 : 1;
        if (i >= n) return false;
        if (body) *body = obj.substr(s, i - s);
        i++;
        return true;
    };
    ws();
    if (i >= n || obj[i] != '{') return "";
    i++;
    std::string out;
    for (;;) {
        ws();
        if (i < n && obj[i] == '}') return out;
        if (i >= n || obj[i] != '"') return "";
        const size_t memberStart = i;
        std::string key;
        if (!str(&key)) return "";
        ws();
        if (i >= n || obj[i] != ':') return "";
        i++;
        ws();
        int depth = 0;
        while (i < n) {
            const char c = obj[i];
            if (c == '"') { if (!str(nullptr)) return ""; continue; }
            if (c == '{' || c == '[') depth++;
            else if (c == '}' || c == ']') { if (depth == 0) break; depth--; }
            else if (c == ',' && depth == 0) break;
            i++;
        }
        if (i >= n) return "";
        size_t end = i;
        while (end > memberStart && (obj[end - 1] == ' ' || obj[end - 1] == '\n' || obj[end - 1] == '\t')) end--;
        bool known = false;
        for (const std::string& m : modeled) known = known || m == key;
        if (!known) out += (out.empty() ? "" : ",") + obj.substr(memberStart, end - memberStart);
        if (obj[i] == ',') i++;
    }
}

inline std::string JsonEscape(const std::string& s) {
    std::string o = "\"";
    for (unsigned char c : s) {
        switch (c) {
            case '"': o += "\\\""; break;
            case '\\': o += "\\\\"; break;
            case '\n': o += "\\n"; break;
            case '\r': o += "\\r"; break;
            case '\t': o += "\\t"; break;
            default:
                if (c < 0x20) { char b[8]; std::snprintf(b, sizeof b, "\\u%04x", c); o += b; }
                else o += (char)c;
        }
    }
    return o + "\"";
}

// Locale-independent shortest-enough double: JSON needs '.', never ','.
inline std::string JsonNum(double v) {
    if (!std::isfinite(v)) v = 0;
    char b[40];
    std::snprintf(b, sizeof b, "%.5f", v);
    std::string s = b;
    for (char& c : s) if (c == ',') c = '.';
    while (s.size() > 1 && s.back() == '0' && s.find('.') != std::string::npos) s.pop_back();
    if (!s.empty() && s.back() == '.') s.pop_back();
    return s;
}

inline double Clamp01(double v) { return v < 0 ? 0 : (v > 1 ? 1 : v); }

inline std::string ControlJson(const EditorControl& c) {
    if (!c.raw.empty()) return c.raw;
    std::string t = TypeName(c.type);
    if (c.type == ControlType::Tap && c.turboHz > 0) t = "turbo";
    std::string o = "{\"type\":" + JsonEscape(t);
    switch (c.type) {
        case ControlType::Joystick:
            o += ",\"cx\":" + JsonNum(Clamp01(c.x)) + ",\"cy\":" + JsonNum(Clamp01(c.y))
               + ",\"radius\":" + JsonNum(c.size) + ",\"up\":" + std::to_string(c.up)
               + ",\"down\":" + std::to_string(c.down) + ",\"left\":" + std::to_string(c.left)
               + ",\"right\":" + std::to_string(c.right);
            break;
        case ControlType::SkillCast:
            o += ",\"x\":" + JsonNum(Clamp01(c.x)) + ",\"y\":" + JsonNum(Clamp01(c.y))
               + ",\"maxDrag\":" + JsonNum(c.size) + ",\"key\":" + std::to_string(c.key);
            break;
        case ControlType::Aim:
            o += ",\"sensitivity\":" + JsonNum(c.sensitivity) + ",\"key\":" + std::to_string(c.key);
            break;
        case ControlType::Shake:
            o += ",\"key\":" + std::to_string(c.key);
            break;
        case ControlType::Macro: {
            const bool arr = !c.macroEvents.empty() && c.macroEvents.front() == '[';
            o += ",\"key\":" + std::to_string(c.key) + ",\"name\":" + JsonEscape(c.macroName)
               + ",\"loops\":" + std::to_string(c.macroLoops < 0 ? 0 : c.macroLoops)
               + ",\"speed\":" + JsonNum(c.macroSpeed > 0 ? c.macroSpeed : 1.0)
               + ",\"events\":" + (arr ? c.macroEvents : std::string("[]"));
            break;
        }
        case ControlType::Tap:
            o += ",\"x\":" + JsonNum(Clamp01(c.x)) + ",\"y\":" + JsonNum(Clamp01(c.y))
               + ",\"key\":" + std::to_string(c.key);
            if (c.turboHz > 0) o += ",\"hz\":" + JsonNum(c.turboHz);
            break;
    }
    // Editor display fields: unknown to the Java controls, which ignore them.
    if (c.type != ControlType::Shake && c.type != ControlType::Macro)
        o += ",\"size\":" + JsonNum(c.size);
    o += ",\"opacity\":" + JsonNum(c.opacity);
    if (!c.extra.empty()) o += "," + c.extra;
    return o + "}";
}

// The v2 `gamepad` section: tap controls bind a button by index into
// `controls`, a joystick marked "left" is the left stick, an aim marked "right"
// is the right stick. Empty string when nothing is bound.
inline std::string GamepadJson(const std::vector<EditorControl>& cs) {
    std::string buttons, left, right;
    for (size_t i = 0; i < cs.size(); i++) {
        const EditorControl& c = cs[i];
        if (c.gamepad.empty()) continue;
        if (c.type == ControlType::Tap) {
            if (!buttons.empty()) buttons += ",";
            buttons += JsonEscape(c.gamepad) + ":" + std::to_string(i);
        } else if (c.type == ControlType::Joystick && left.empty()) {
            left = std::to_string(i);
        } else if (c.type == ControlType::Aim && right.empty()) {
            right = "{\"pxPerSec\":" + JsonNum(c.aimPxPerSec > 0 ? c.aimPxPerSec : 600) + "}";
        }
    }
    std::string o;
    auto add = [&o](const std::string& kv) { o += (o.empty() ? "" : ",") + kv; };
    if (!buttons.empty()) add("\"buttons\":{" + buttons + "}");
    if (!left.empty()) add("\"leftStick\":" + left);
    if (!right.empty()) add("\"rightStick\":" + right);
    return o.empty() ? "" : "{" + o + "}";
}

// `bindingsJson` is the profile's existing v1 plain-tap array, carried through
// untouched ("[]" when none). `packageName` empty omits the field.
inline std::string SerializeProfile(const std::string& name, const std::string& packageName,
                                    const std::string& bindingsJson,
                                    const std::vector<EditorControl>& controls) {
    std::string o = "{\"name\":" + JsonEscape(name);
    if (!packageName.empty()) o += ",\"package\":" + JsonEscape(packageName);
    o += ",\"version\":2,\"bindings\":" + (bindingsJson.empty() ? std::string("[]") : bindingsJson);
    o += ",\"controls\":[";
    for (size_t i = 0; i < controls.size(); i++) o += (i ? "," : "") + ControlJson(controls[i]);
    o += "]";
    std::string gp = GamepadJson(controls);
    if (!gp.empty()) o += ",\"gamepad\":" + gp;
    return o + "}";
}

}  // namespace macapk::overlay
