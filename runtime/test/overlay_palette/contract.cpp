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
    std::vector<EditorControl> cs = {tap, turbo, stick, skill, aim, shake, macro};
    std::printf("%s\n", SerializeProfile("Palette \"Test\"", "com.example.game",
        "[{\"keyCode\":22,\"x\":0.875,\"y\":0.75,\"label\":\"Gas\"}]", cs).c_str());
    std::printf("%s\n", SerializeProfile("Empty", "", "", {}).c_str());
    return 0;
}
