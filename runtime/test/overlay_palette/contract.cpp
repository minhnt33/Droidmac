// P3-OVERLAY-PALETTE host test: prints editor-serialized v2 profiles, one per
// line, for OverlayModelJsonTest (Java) to feed through the v2 parser.
#include <cstdio>
#include <vector>
#include "overlay_model.h"

using namespace macapk::overlay;

int main() {
    EditorControl tap; tap.type = ControlType::Tap; tap.x = 0.5; tap.y = 0.25; tap.key = 34; tap.gamepad = "a";
    EditorControl turbo = tap; turbo.key = 35; turbo.turboHz = 8; turbo.gamepad = "x";
    EditorControl stick; stick.type = ControlType::Joystick; stick.x = 0.2; stick.y = 0.7; stick.size = 0.12;
    stick.up = 51; stick.down = 47; stick.left = 29; stick.right = 32; stick.gamepad = "left";
    EditorControl skill; skill.type = ControlType::SkillCast; skill.x = 0.8; skill.y = 0.6; skill.size = 0.2; skill.key = 45;
    EditorControl aim; aim.type = ControlType::Aim; aim.sensitivity = 1.5; aim.gamepad = "right";
    EditorControl shake; shake.type = ControlType::Shake; shake.key = 44;
    EditorControl macro; macro.type = ControlType::Macro; macro.key = 41;
    macro.macroLoops = 3; macro.macroSpeed = 1.5; macro.macroName = "farm";
    macro.macroEvents = "[[0,\"ptr 0 10 20\"],[80,\"ptr 1 10 20\"]]";
    std::vector<EditorControl> cs = {tap, turbo, stick, skill, aim, shake, macro};
    std::printf("%s\n", SerializeProfile("Palette \"Test\"", "com.example.game",
        "[{\"keyCode\":22,\"x\":0.875,\"y\":0.75,\"label\":\"Gas\"}]", cs).c_str());
    std::printf("%s\n", SerializeProfile("Empty", "", "", {}).c_str());
    // Fields the editor does not model must survive load -> edit -> save.
    EditorControl rt1; rt1.type = ControlType::Tap; rt1.x = 0.1; rt1.key = 34;  // x edited
    rt1.extra = ExtraMembers("{\"type\":\"tap\",\"x\":0.5,\"y\":0.5,\"key\":34,\"pressMs\":120,\"id\":\"btn-a\","
        "\"nested\":{\"a\":[1,\"}\",2]},\"future\":\"v,\\\"q\\\"\",\"opacity\":1}", ModeledKeys(ControlType::Tap));
    EditorControl rt2; rt2.type = ControlType::Joystick; rt2.up = 51;
    rt2.extra = ExtraMembers("{\"type\":\"joystick\",\"cx\":0.2,\"cy\":0.7,\"radius\":0.12,\"up\":51,\"down\":47,"
        "\"left\":29,\"right\":32,\"walkKey\":59,\"walkScale\":0.4,\"smoothTicks\":6,\"size\":0.12}",
        ModeledKeys(ControlType::Joystick));
    EditorControl rt3; rt3.type = ControlType::Macro; rt3.key = 41;
    rt3.extra = ExtraMembers("{\"type\":\"macro\",\"key\":41,\"id\":\"m-1\",\"events\":[]}", ModeledKeys(ControlType::Macro));
    std::printf("%s\n", SerializeProfile("RoundTrip", "", "", {rt1, rt2, rt3}).c_str());
    return 0;
}
