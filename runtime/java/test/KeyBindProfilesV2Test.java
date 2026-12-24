package com.macapk.loader;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

import org.json.JSONArray;
import org.json.JSONObject;

/** Host unit test for KeyBindProfiles v2 (AC-25). Plain main(); exits 1 on failure. */
public final class KeyBindProfilesV2Test {
    private static int failures;

    private static void check(boolean ok, String what) {
        System.out.println((ok ? "PASS " : "FAIL ") + what);
        if (!ok) failures++;
    }

    private static String read(File f) throws Exception {
        return new String(Files.readAllBytes(f.toPath()), StandardCharsets.UTF_8);
    }

    private static void write(File f, String s) throws Exception {
        f.getParentFile().mkdirs();
        Files.write(f.toPath(), s.getBytes(StandardCharsets.UTF_8));
    }

    /** Byte-for-byte what the pre-v2 writer (git HEAD before this change) wrote
     *  for Profile("Legacy", "com.example.game", [Binding(21, 0.125, 0.75, "Brake")]). */
    private static final String V1_TEXT = "{\n"
        + "  \"name\": \"Legacy\",\n"
        + "  \"package\": \"com.example.game\",\n"
        + "  \"bindings\": [\n"
        + "    {\n"
        + "      \"keyCode\": 21,\n"
        + "      \"x\": 0.125,\n"
        + "      \"y\": 0.75,\n"
        + "      \"label\": \"Brake\"\n"
        + "    }\n"
        + "  ]\n"
        + "}";

    public static void main(String[] args) throws Exception {
        File home = Files.createTempDirectory("kbv2-home").toFile();
        System.setProperty("user.home", home.getAbsolutePath());
        File dir = new File(home, "Library/Application Support/Droidmac/keybinds");

        // 1. v1 file on disk (no version field) loads as v1 and re-saves byte-identically.
        write(new File(dir, "Legacy.json"), V1_TEXT);
        KeyBindProfiles.Profile v1 = KeyBindProfiles.load("Legacy");
        check(v1 != null && v1.version == 1, "missing version loads as v1");
        check(v1 != null && v1.bindings.size() == 1 && v1.controls.isEmpty(), "v1 has bindings, no controls");
        check(KeyBindProfiles.save(v1), "v1 save succeeds");
        String after = read(new File(dir, "Legacy.json"));
        check(V1_TEXT.equals(after), "v1 round-trip is byte-identical (no version field added)");

        // 1b. a v1 profile built in code writes no version/controls keys.
        List<KeyBindProfiles.Binding> bs = Arrays.asList(
            new KeyBindProfiles.Binding(22, 0.875f, 0.75f, "Gas"));
        KeyBindProfiles.save(new KeyBindProfiles.Profile("Built", null, bs));
        JSONObject built = new JSONObject(read(new File(dir, "Built.json")));
        check(!built.has("version") && !built.has("controls"), "plain profile stays v1 on save");

        // 2. v2 write, unknown fields (top-level and inside a control) survive load/save.
        String v2Text = "{\"name\":\"Rich\",\"package\":\"com.example.rich\",\"version\":2,"
            + "\"futureTopLevel\":{\"a\":[1,2,3]},\"editorState\":\"zoom=2\","
            + "\"bindings\":[{\"keyCode\":29,\"x\":0.1,\"y\":0.2,\"label\":\"A\"}],"
            + "\"controls\":[{\"type\":\"joystick\",\"cx\":0.2,\"cy\":0.7,\"futureCtl\":true}]}";
        write(new File(dir, "Rich.json"), v2Text);
        KeyBindProfiles.Profile rich = KeyBindProfiles.load("Rich");
        check(rich != null && rich.version == 2 && rich.controls.size() == 1, "v2 loads with controls");
        check(KeyBindProfiles.save(rich), "v2 save succeeds");
        JSONObject back = new JSONObject(read(new File(dir, "Rich.json")));
        check(back.optInt("version") == 2, "v2 writes version: 2");
        check(back.optString("editorState").equals("zoom=2"), "unknown string field preserved");
        check(back.optJSONObject("futureTopLevel") != null
              && back.optJSONObject("futureTopLevel").optJSONArray("a").length() == 3, "unknown nested field preserved");
        check(back.optJSONArray("controls").optJSONObject(0).optBoolean("futureCtl"), "unknown field inside a control preserved");
        check(back.optJSONArray("bindings").length() == 1, "plain taps stay in bindings");

        // 2b. editor-style rebuild via with() keeps unknown fields; controls force v2.
        List<JSONObject> ctl = new ArrayList<>();
        ctl.add(new JSONObject("{\"type\":\"swipe\"}"));
        KeyBindProfiles.Profile edited = rich.with(bs, ctl);
        KeyBindProfiles.save(edited);
        JSONObject back2 = new JSONObject(read(new File(dir, "Rich.json")));
        check("zoom=2".equals(back2.optString("editorState")) && back2.optJSONArray("controls").length() == 1,
              "with() keeps unknown fields and swaps controls");
        KeyBindProfiles.Profile upgraded = new KeyBindProfiles.Profile("Up", null, bs, 1, ctl, null);
        check(upgraded.version == 2, "controls force v2");

        // 3. v1 reader (the old parse logic: reads only name/package/bindings) reads a v2 file.
        JSONObject root = new JSONObject(read(new File(dir, "Rich.json")));
        JSONArray arr = root.optJSONArray("bindings");
        JSONObject first = arr == null ? null : arr.optJSONObject(0);
        check(first != null && first.optInt("keyCode", 0) == 22 && Math.abs(first.optDouble("x") - 0.875) < 1e-6
              && "Gas".equals(first.optString("label")) && "Rich".equals(root.optString("name"))
              && "com.example.rich".equals(root.optString("package")), "v1-style reader parses v2 bindings");

        // 4. reload hook fires on save, not after removal.
        final List<String> seen = new ArrayList<>();
        KeyBindProfiles.ReloadListener l = new KeyBindProfiles.ReloadListener() {
            @Override public void onProfileSaved(String n) { seen.add(n); }
        };
        KeyBindProfiles.addReloadListener(l);
        KeyBindProfiles.save(new KeyBindProfiles.Profile("Hooked", null, bs));
        KeyBindProfiles.removeReloadListener(l);
        KeyBindProfiles.save(new KeyBindProfiles.Profile("Hooked2", null, bs));
        check(seen.equals(Arrays.asList("Hooked")), "reload listener fires on save, stops after remove: " + seen);

        // 5. import/export file name and round-trip.
        check("Rich.droidmac-keys.json".equals(KeyBindProfiles.exportFileName("Rich")), "export file name");
        File outDir = new File(home, "export");
        File exported = KeyBindProfiles.exportProfile("Rich", outDir);
        check(exported != null && exported.getName().equals("Rich.droidmac-keys.json"), "exportProfile writes .droidmac-keys.json");
        check(!KeyBindProfiles.list().contains("Rich.droidmac-keys"), "export suffix files are not listed as profiles");
        new File(dir, "Rich.json").delete();
        String imported = KeyBindProfiles.importProfile(exported);
        KeyBindProfiles.Profile re = KeyBindProfiles.load("Rich");
        check("Rich".equals(imported) && re != null && re.version == 2 && re.controls.size() == 1
              && "zoom=2".equals(re.extras.optString("editorState")), "import restores profile incl. unknown fields");
        File bad = new File(outDir, "notes.json");
        write(bad, "{}");
        check(KeyBindProfiles.importProfile(bad) == null, "import rejects a file without the .droidmac-keys.json suffix");

        // 6. autoSelectForPackage still works.
        try {
            KeyBindProfiles.autoSelectForPackage("com.example.game");
        } catch (UnsatisfiedLinkError e) {
            // setActive() assigns the profile before logging via native NativeLog,
            // which is absent on a bare host JVM.
        }
        check("Legacy".equals(KeyBindProfiles.activeName()), "autoSelectForPackage still selects by package");

        System.out.println(failures == 0 ? "ALL PASS" : failures + " FAILURE(S)");
        System.exit(failures == 0 ? 0 : 1);
    }
}
