package com.macapk.loader;

import java.io.File;
import java.lang.reflect.Method;
import java.net.URL;
import java.net.URLClassLoader;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Iterator;
import java.util.List;

import org.json.JSONArray;
import org.json.JSONObject;

/**
 * Contract test for KeyBindProfiles v2 (AC-25, task P3-PROFILES-V2). Host JVM,
 * plain main; nonzero exit on any failed check.
 */
public class KeyBindProfilesContractTest {

    static int checks = 0, failures = 0;

    static void check(boolean ok, String what) {
        checks++;
        if (!ok) { failures++; System.err.println("FAIL: " + what); }
    }

    static boolean deepEq(Object a, Object b) throws Exception {
        if (a instanceof JSONObject && b instanceof JSONObject) {
            JSONObject x = (JSONObject) a, y = (JSONObject) b;
            if (x.length() != y.length()) return false;
            for (Iterator<String> it = x.keys(); it.hasNext(); ) {
                String k = it.next();
                if (!y.has(k) || !deepEq(x.get(k), y.get(k))) return false;
            }
            return true;
        }
        if (a instanceof JSONArray && b instanceof JSONArray) {
            JSONArray x = (JSONArray) a, y = (JSONArray) b;
            if (x.length() != y.length()) return false;
            for (int i = 0; i < x.length(); i++) if (!deepEq(x.get(i), y.get(i))) return false;
            return true;
        }
        if (a instanceof Number && b instanceof Number)
            return ((Number) a).doubleValue() == ((Number) b).doubleValue();
        return a.equals(b);
    }

    static File dir;

    static File profFile(String name) {
        return new File(dir, "Library/Application Support/Droidmac/keybinds/" + name + ".json");
    }

    static void put(String name, String text) throws Exception {
        File f = profFile(name);
        f.getParentFile().mkdirs();
        Files.write(f.toPath(), text.getBytes(StandardCharsets.UTF_8));
    }

    static byte[] bytes(String name) throws Exception {
        return Files.readAllBytes(profFile(name).toPath());
    }

    static final String V1 =
        "{\"name\":\"alpha\",\"package\":\"com.x.y\",\"bindings\":["
        + "{\"keyCode\":21,\"x\":0.25,\"y\":0.75,\"label\":\"Left\"},"
        + "{\"keyCode\":22,\"x\":0.5,\"y\":0.5,\"label\":\"Right\"}]}";

    static final String V2 =
        "{\"name\":\"beta\",\"version\":2,\"futureTop\":{\"a\":[1,2,3],\"b\":\"z\"},\"flag\":true,"
        + "\"bindings\":[{\"keyCode\":29,\"x\":0.125,\"y\":0.25,\"label\":\"A\"}],"
        + "\"controls\":["
        + "{\"type\":\"hologram\",\"mystery\":{\"k\":[true,null]},\"n\":7},"
        + "{\"type\":\"joystick\",\"keyCode\":30,\"x\":0.3,\"y\":0.4,\"unknownInside\":\"keepme\"}]}";

    public static void main(String[] args) throws Exception {
        if (!"99".equals(System.getenv("MACAPK_LOG_LEVEL"))) {
            // NativeLog.print is native; silence it via its documented env knob in a child JVM.
            ProcessBuilder pb = new ProcessBuilder(
                System.getProperty("java.home") + "/bin/java", "-cp",
                System.getProperty("java.class.path"), KeyBindProfilesContractTest.class.getName());
            pb.environment().put("MACAPK_LOG_LEVEL", "99");
            pb.inheritIO();
            System.exit(pb.start().waitFor());
        }
        dir = Files.createTempDirectory("kbc-home").toFile();
        System.setProperty("user.home", dir.getAbsolutePath());

        // v1: no version key loads as v1; save->load->save byte-stable, no version added.
        put("alpha", V1);
        KeyBindProfiles.Profile p1 = KeyBindProfiles.load("alpha");
        check(p1 != null, "v1 loads");
        check(p1.version == KeyBindProfiles.VERSION_1, "missing version is v1");
        check(p1.bindings.size() == 2 && p1.bindings.get(0).keyCode == 21, "v1 bindings parsed");
        check(KeyBindProfiles.save(p1), "v1 save ok");
        byte[] b1 = bytes("alpha");
        check(!new JSONObject(new String(b1, StandardCharsets.UTF_8)).has("version"),
              "v1 save adds no version key");
        check(deepEq(new JSONObject(V1), new JSONObject(new String(b1, StandardCharsets.UTF_8))),
              "v1 round-trip same meaning");
        KeyBindProfiles.save(KeyBindProfiles.load("alpha"));
        check(Arrays.equals(b1, bytes("alpha")), "v1 save->load->save byte-stable");

        // v2: unknown top-level fields, unknown control type, unknown fields in known control.
        put("beta", V2);
        KeyBindProfiles.Profile p2 = KeyBindProfiles.load("beta");
        check(p2 != null && p2.version == KeyBindProfiles.VERSION_2, "v2 loads as v2");
        check(KeyBindProfiles.save(p2), "v2 save ok");
        JSONObject out2 = new JSONObject(new String(bytes("beta"), StandardCharsets.UTF_8));
        check(deepEq(new JSONObject(V2), out2), "v2 load->save preserves unknown fields/controls");
        check(out2.optInt("version", -1) == 2, "v2 writes version 2");

        // v2 save from a new profile: taps in bindings, other types in controls.
        List<KeyBindProfiles.Binding> taps = new ArrayList<>();
        taps.add(new KeyBindProfiles.Binding(51, 0.6f, 0.7f, "W"));
        List<JSONObject> ctl = new ArrayList<>();
        ctl.add(new JSONObject("{\"type\":\"dpad\",\"x\":0.2,\"y\":0.8}"));
        KeyBindProfiles.Profile np = new KeyBindProfiles.Profile("gamma", null, taps,
            KeyBindProfiles.VERSION_2, ctl, null);
        check(KeyBindProfiles.save(np), "new v2 save ok");
        JSONObject g = new JSONObject(new String(bytes("gamma"), StandardCharsets.UTF_8));
        check(g.optInt("version", -1) == 2, "new v2 has version 2");
        check(g.getJSONArray("bindings").length() == 1
              && g.getJSONArray("bindings").getJSONObject(0).getInt("keyCode") == 51,
              "plain tap stays in bindings");
        check(g.getJSONArray("controls").length() == 1
              && "dpad".equals(g.getJSONArray("controls").getJSONObject(0).getString("type")),
              "other type goes in controls");

        // v1-style reader: reads only bindings array of the v2 file.
        JSONArray legacy = g.getJSONArray("bindings");
        check(legacy.getJSONObject(0).getInt("keyCode") == 51
              && legacy.getJSONObject(0).getDouble("x") > 0.59
              && legacy.getJSONObject(0).getDouble("x") < 0.61
              && "W".equals(legacy.getJSONObject(0).getString("label")),
              "v1-style reader gets taps from v2 bindings");
        JSONObject b2 = new JSONObject(new String(bytes("beta"), StandardCharsets.UTF_8));
        check(b2.getJSONArray("bindings").getJSONObject(0).getInt("keyCode") == 29,
              "v1-style reader gets taps from loaded-saved v2 file");

        // Export / import.
        check(KeyBindProfiles.exportFileName("beta").endsWith(".droidmac-keys.json"),
              "exportFileName suffix");
        File exp = new File(dir, "exports");
        File ef = KeyBindProfiles.exportProfile("beta", exp);
        check(ef != null && ef.isFile() && ef.getName().endsWith(".droidmac-keys.json"),
              "export writes .droidmac-keys.json");
        check(KeyBindProfiles.exportProfile("does-not-exist", exp) == null, "export missing -> null");
        // Exported into the profiles dir itself must not show up in list().
        File kb = profFile("x").getParentFile();
        File inside = KeyBindProfiles.exportProfile("alpha", kb);
        check(inside != null && inside.isFile(), "export into profiles dir");
        check(!KeyBindProfiles.list().contains("alpha.droidmac-keys")
              && KeyBindProfiles.list().containsAll(Arrays.asList("alpha", "beta", "gamma")),
              "exported files not in list(), real ones are");
        for (String n : KeyBindProfiles.list())
            check(!n.contains("droidmac-keys"), "list entry clean: " + n);
        profFile("beta").delete();
        String imp = KeyBindProfiles.importProfile(ef);
        check("beta".equals(imp), "import returns saved name");
        KeyBindProfiles.Profile back = KeyBindProfiles.load("beta");
        check(back != null && back.version == 2
              && deepEq(new JSONObject(V2),
                        new JSONObject(new String(bytes("beta"), StandardCharsets.UTF_8))),
              "export->import round-trips");
        File junk = new File(dir, "notprofile.json");
        Files.write(junk.toPath(), "{}".getBytes(StandardCharsets.UTF_8));
        check(KeyBindProfiles.importProfile(junk) == null, "import of non-export file rejected");

        // Reload hook.
        final List<String> got = new ArrayList<>();
        final List<String> got2 = new ArrayList<>();
        KeyBindProfiles.ReloadListener thrower = new KeyBindProfiles.ReloadListener() {
            public void onProfileSaved(String n) { throw new RuntimeException("boom"); }
        };
        KeyBindProfiles.ReloadListener l1 = new KeyBindProfiles.ReloadListener() {
            public void onProfileSaved(String n) { got.add(n); }
        };
        KeyBindProfiles.ReloadListener l2 = new KeyBindProfiles.ReloadListener() {
            public void onProfileSaved(String n) { got2.add(n); }
        };
        KeyBindProfiles.addReloadListener(thrower);
        KeyBindProfiles.addReloadListener(l1);
        KeyBindProfiles.addReloadListener(l2);
        check(KeyBindProfiles.save(new KeyBindProfiles.Profile("delta", null, taps)),
              "save with throwing listener still succeeds");
        check(got.equals(Arrays.asList("delta")), "listener fired with profile name");
        check(got2.equals(Arrays.asList("delta")), "throwing listener does not block others");
        KeyBindProfiles.removeReloadListener(l1);
        KeyBindProfiles.save(new KeyBindProfiles.Profile("delta", null, taps));
        check(got.size() == 1, "removed listener does not fire");
        check(got2.size() == 2, "remaining listener still fires");
        int before = got2.size();
        check(!KeyBindProfiles.save(null), "save(null) false");
        check(got2.size() == before, "no reload on failed save");
        KeyBindProfiles.removeReloadListener(thrower);
        KeyBindProfiles.removeReloadListener(l2);

        // installDefaultsIfAbsent: installs a shipped profile, never overwrites.
        File res = Files.createTempDirectory("kbc-res").toFile();
        File rd = new File(res, "com/macapk/loader/keybinds");
        rd.mkdirs();
        Files.write(new File(rd, "index.txt").toPath(), "shipped1.json\nshipped2.json\n".getBytes(StandardCharsets.UTF_8));
        String s1 = "{\"name\":\"shipped1\",\"bindings\":[]}";
        Files.write(new File(rd, "shipped1.json").toPath(), s1.getBytes(StandardCharsets.UTF_8));
        Files.write(new File(rd, "shipped2.json").toPath(), "{\"name\":\"shipped2\",\"bindings\":[]}".getBytes(StandardCharsets.UTF_8));
        put("shipped2", "{\"name\":\"shipped2\",\"bindings\":[],\"user\":\"tuned\"}");
        byte[] userBytes = bytes("shipped2");
        URL self = KeyBindProfilesContractTest.class.getProtectionDomain().getCodeSource().getLocation();
        try (URLClassLoader cl = new URLClassLoader(new URL[] { res.toURI().toURL(), self },
                                                   ClassLoader.getPlatformClassLoader())) {
            Class<?> c = cl.loadClass("com.macapk.loader.KeyBindProfiles");
            Method m = c.getMethod("installDefaultsIfAbsent");
            try {
                m.invoke(null);
            } catch (java.lang.reflect.InvocationTargetException e) {
                // NativeLog.i is native; host JVM has no lib. File write precedes the log.
                if (!(e.getCause() instanceof UnsatisfiedLinkError)) throw e;
            }
        }
        check(profFile("shipped1").isFile()
              && Arrays.equals(bytes("shipped1"), s1.getBytes(StandardCharsets.UTF_8)),
              "installDefaultsIfAbsent installs shipped profile");
        check(Arrays.equals(userBytes, bytes("shipped2")),
              "installDefaultsIfAbsent does not overwrite existing file");

        if (failures > 0) {
            System.err.println("KeyBindProfilesContractTest: " + failures + " FAILED of " + checks);
            System.exit(1);
        }
        System.out.println("KeyBindProfilesContractTest OK (" + checks + " checks)");
    }
}
