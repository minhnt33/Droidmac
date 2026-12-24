package com.macapk.loader;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Iterator;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;

import org.json.JSONArray;
import org.json.JSONObject;

/**
 * Keyboard-to-screen-coordinate bindings, so a touch-only Android game is
 * playable on a Mac keyboard. Owner request 2026-07-28; design notes in
 * docs/keybind-profiles-design_2026-07-28.md.
 *
 * <p>Coordinates are stored NORMALISED to [0,1], never as raw pixels. The window
 * is resizable and the runtime composes at several different drawable sizes
 * (3244x1796 and 3244x1860 both appear depending on whether window chrome is
 * included), so a pixel binding breaks the moment anything changes. Normalised
 * coordinates are resolution-, DPI- and resize-independent for free.
 *
 * <p>The reference frame is the CONTENT rect -- the surface with the status-bar
 * inset excluded -- which is the same space {@code TouchDispatcher} converts a
 * real click into. Binding against the raw window instead would drift as the
 * window shape changes, because cocos2d-x and friends letterbox.
 *
 * <p>This class owns the MODEL and its persistence only. Injection lives in
 * {@link TouchDispatcher}, which already holds the pointer state and the
 * coordinate transform a real click goes through.
 */
public final class KeyBindProfiles {

    private KeyBindProfiles() { }

    private static boolean pathsLogged;

    /** One key mapped to one point, with a human label for the editor UI. */
    public static final class Binding {
        public final int    keyCode;   // Android KEYCODE_* (KeyEvent constants)
        public final float  nx, ny;    // normalised [0,1] within the CONTENT rect
        public final String label;

        public Binding(int keyCode, float nx, float ny, String label) {
            this.keyCode = keyCode;
            this.nx = nx;
            this.ny = ny;
            this.label = label == null ? "" : label;
        }
    }

    /** Profile file format: v1 has no {@code version} field (plain taps in
     *  {@code bindings}); v2 writes {@code "version": 2} and adds a
     *  {@code controls} array for the richer control types. */
    public static final int VERSION_1 = 1;
    public static final int VERSION_2 = 2;

    /** Suffix of an exported / importable profile file. */
    public static final String EXPORT_SUFFIX = ".droidmac-keys.json";

    /** A named set of bindings, optionally auto-selected for one package. */
    public static final class Profile {
        public final String        name;
        public final String        packageName;   // may be null: applies to anything
        public final List<Binding> bindings;
        /** File format version this profile will be written as. A profile with
         *  {@link #controls} is always v2; a v1 profile stays v1 on save. */
        public final int           version;
        /** v2 control entries, kept as raw JSON so a control type this build
         *  does not know survives a load/save. Empty for v1. */
        public final List<JSONObject> controls;
        /** Top-level fields this class does not model, preserved on save. */
        final JSONObject           extras;

        public Profile(String name, String packageName, List<Binding> bindings) {
            this(name, packageName, bindings, VERSION_1, null, null);
        }

        public Profile(String name, String packageName, List<Binding> bindings,
                       int version, List<JSONObject> controls, JSONObject extras) {
            this.name        = name;
            this.packageName = packageName;
            this.bindings    = bindings == null
                ? Collections.<Binding>emptyList()
                : Collections.unmodifiableList(new ArrayList<>(bindings));
            this.controls    = controls == null
                ? Collections.<JSONObject>emptyList()
                : Collections.unmodifiableList(new ArrayList<>(controls));
            this.version     = (version >= VERSION_2 || !this.controls.isEmpty())
                ? VERSION_2 : VERSION_1;
            this.extras      = extras == null ? new JSONObject() : extras;
        }

        /** Same profile with new content, carrying the unknown fields over so an
         *  editor save does not drop them. */
        public Profile with(List<Binding> newBindings, List<JSONObject> newControls) {
            return new Profile(name, packageName, newBindings, version, newControls, extras);
        }

        /** The binding for a key code, or null. Linear scan: a profile has a
         *  handful of entries, and this runs once per key event. */
        public Binding forKey(int keyCode) {
            for (Binding b : bindings) if (b.keyCode == keyCode) return b;
            return null;
        }

        /** The v2 {@code gamepad} section (button -> control index, left stick,
         *  right stick aim), or null. It rides in {@link #extras}, so a build that
         *  predates it round-trips it untouched. */
        public JSONObject gamepad() { return extras.optJSONObject("gamepad"); }
    }

    // ---- storage -----------------------------------------------------------
    //
    // Alongside the Swift launcher's own state, which already lives at
    // ~/Library/Application Support/Droidmac/installed_apps.json -- one location
    // for user-level Mac.apk state rather than inventing a second.

    private static synchronized File profilesDir() {
        String home = System.getProperty("user.home");
        File directory = new File(home + "/Library/Application Support/Droidmac/keybinds");
        if (!pathsLogged && "1".equals(System.getenv("MACAPK_PATHS_DEBUG"))) {
            System.err.println("[paths] component=java root=" + directory.getAbsolutePath());
            pathsLogged = true;
        }
        return directory;
    }

    private static File profileFile(String name) {
        return new File(profilesDir(), sanitize(name) + ".json");
    }

    /** Profile names double as FILE names, so keep them to a safe alphabet
     *  rather than trusting whatever the editor UI passed in. */
    private static String sanitize(String name) {
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < name.length() && sb.length() < 64; i++) {
            char c = name.charAt(i);
            if (Character.isLetterOrDigit(c) || c == '-' || c == '_' || c == ' ')
                sb.append(c);
        }
        String s = sb.toString().trim();
        return s.isEmpty() ? "profile" : s;
    }

    /** Every saved profile name, sorted. Never null. */
    public static List<String> list() {
        List<String> out = new ArrayList<>();
        File[] files = profilesDir().listFiles();
        if (files != null) {
            for (File f : files) {
                String n = f.getName();
                if (n.endsWith(".json") && !n.endsWith(EXPORT_SUFFIX)) out.add(n.substring(0, n.length() - 5));
            }
        }
        Collections.sort(out);
        return out;
    }

    /** Load one profile by name, or null if it is missing or unreadable. A
     *  corrupt file must not take the app down, so this swallows and logs. */
    public static Profile load(String name) {
        File f = profileFile(name);
        if (!f.isFile()) return null;
        try {
            return parse(new String(Files.readAllBytes(f.toPath()),
                                    StandardCharsets.UTF_8), name);
        } catch (Throwable t) {
            NativeLog.w("Mac.apk.KeyBind", "load(" + name + ") failed: " + t);
            return null;
        }
    }

    /** Parse profile JSON of either version. A missing {@code version} is v1.
     *  Package-private for the host unit test. */
    static Profile parse(String text, String fallbackName) throws org.json.JSONException {
        JSONObject root = new JSONObject(text);
        JSONArray arr = root.optJSONArray("bindings");
        List<Binding> bs = new ArrayList<>();
        for (int i = 0; arr != null && i < arr.length(); i++) {
            JSONObject o = arr.optJSONObject(i);
            if (o == null) continue;
            bs.add(new Binding(
                o.optInt("keyCode", 0),
                (float) o.optDouble("x", 0.0),
                (float) o.optDouble("y", 0.0),
                o.optString("label", "")));
        }
        int version = root.optInt("version", VERSION_1);
        List<JSONObject> controls = new ArrayList<>();
        JSONArray carr = version >= VERSION_2 ? root.optJSONArray("controls") : null;
        for (int i = 0; carr != null && i < carr.length(); i++) {
            JSONObject o = carr.optJSONObject(i);
            if (o != null) controls.add(o);
        }
        JSONObject extras = new JSONObject();
        for (Iterator<String> it = root.keys(); it.hasNext(); ) {
            String k = it.next();
            if (!isModelled(k, version)) extras.put(k, root.opt(k));
        }
        return new Profile(root.optString("name", fallbackName),
                           root.has("package") ? root.optString("package") : null,
                           bs, version, controls, extras);
    }

    /** A v1 file never owned a {@code controls} field, so one found there is an
     *  unknown field to preserve, not a v2 array to interpret. */
    private static boolean isModelled(String key, int version) {
        return "name".equals(key) || "package".equals(key) || "bindings".equals(key)
            || "version".equals(key) || ("controls".equals(key) && version >= VERSION_2);
    }

    /** Serialise to the on-disk shape. A v1 profile without extras produces
     *  exactly the bytes the pre-v2 writer did. */
    static JSONObject toJson(Profile p) throws org.json.JSONException {
        JSONArray arr = new JSONArray();
        for (Binding b : p.bindings) {
            JSONObject o = new JSONObject();
            o.put("keyCode", b.keyCode);
            o.put("x", (double) b.nx);
            o.put("y", (double) b.ny);
            o.put("label", b.label);
            arr.put(o);
        }
        JSONObject root = new JSONObject();
        root.put("name", p.name);
        if (p.packageName != null) root.put("package", p.packageName);
        root.put("bindings", arr);
        if (p.version >= VERSION_2) {
            root.put("version", VERSION_2);
            JSONArray carr = new JSONArray();
            for (JSONObject c : p.controls) carr.put(c);
            root.put("controls", carr);
        }
        for (Iterator<String> it = p.extras.keys(); it.hasNext(); ) {
            String k = it.next();
            if (!root.has(k)) root.put(k, p.extras.opt(k));
        }
        return root;
    }

    /** Persist a profile. Returns false (and logs) rather than throwing. On
     *  success every registered {@link ReloadListener} is told. */
    public static boolean save(Profile p) {
        if (p == null || p.name == null) return false;
        try {
            File dir = profilesDir();
            if (!dir.isDirectory() && !dir.mkdirs()) {
                NativeLog.w("Mac.apk.KeyBind", "cannot create " + dir);
                return false;
            }
            byte[] out = toJson(p).toString(2).getBytes(StandardCharsets.UTF_8);
            // Write beside the target and rename over it: the native side polls the
            // profile every 0.4 s and must never read a half-written file.
            File dest = profileFile(p.name);
            java.nio.file.Path tmp = java.nio.file.Files.createTempFile(dir.toPath(), "save-", ".tmp");
            try {
                try (FileOutputStream fos = new FileOutputStream(tmp.toFile())) {
                    fos.write(out);
                    fos.getFD().sync();
                }
                try {
                    java.nio.file.Files.move(tmp, dest.toPath(),
                        java.nio.file.StandardCopyOption.REPLACE_EXISTING,
                        java.nio.file.StandardCopyOption.ATOMIC_MOVE);
                } catch (java.nio.file.AtomicMoveNotSupportedException e) {
                    java.nio.file.Files.move(tmp, dest.toPath(),
                        java.nio.file.StandardCopyOption.REPLACE_EXISTING);
                }
            } finally {
                java.nio.file.Files.deleteIfExists(tmp);
            }
        } catch (Throwable t) {
            NativeLog.w("Mac.apk.KeyBind", "save(" + p.name + ") failed: " + t);
            return false;
        }
        // The running app must pick the new content up without a restart: when
        // the saved profile is the active one, swap it in (a new object, so the
        // dispatcher's identity check rebuilds its controls and gamepad mapping).
        if (p.name.equals(activeName())) setActive(p);
        fireReload(p.name);
        return true;
    }

    /**
     * Entry point for the overlay editor: parse the v2 JSON it built, force it
     * to v2, and save it (which reloads the profile if it is the active one).
     * Called from native code over JNI, so it never throws.
     */
    public static boolean saveFromEditor(String json) {
        if (json == null) return false;
        try {
            JSONObject shape = new JSONObject(json);
            if (!shape.has("controls") && !shape.has("bindings")) {
                NativeLog.w("Mac.apk.KeyBind", "editor save has neither controls nor bindings: rejected");
                return false;
            }
            Profile p = parse(json, null);
            if (p.name == null || p.name.isEmpty()) {
                NativeLog.w("Mac.apk.KeyBind", "editor save without a profile name");
                return false;
            }
            // The editor only models controls + gamepad: carry the stored profile's
            // other unknown top-level fields over, and keep a stored package when
            // the editor did not know one.
            Profile old = load(p.name);
            JSONObject extras = new JSONObject();
            if (old != null) for (Iterator<String> it = old.extras.keys(); it.hasNext(); ) {
                String k = it.next();
                if (!"gamepad".equals(k)) extras.put(k, old.extras.opt(k));
            }
            for (Iterator<String> it = p.extras.keys(); it.hasNext(); ) {
                String k = it.next();
                extras.put(k, p.extras.opt(k));
            }
            String pkg = p.packageName != null ? p.packageName : old == null ? null : old.packageName;
            boolean saved = save(new Profile(p.name, pkg, p.bindings, VERSION_2, p.controls, extras));
            if (saved && activeName() == null) setActiveByName(p.name);
            return saved;
        } catch (Throwable t) {
            NativeLog.w("Mac.apk.KeyBind", "editor save rejected: " + t);
            return false;
        }
    }

    // ---- reload hook -------------------------------------------------------

    /** Called after a profile was written, so the live dispatcher can pick up
     *  the new content. The overlay editor's save is the intended trigger. */
    public interface ReloadListener {
        void onProfileSaved(String name);
    }

    private static final List<ReloadListener> sListeners = new CopyOnWriteArrayList<>();

    public static void addReloadListener(ReloadListener l) {
        if (l != null && !sListeners.contains(l)) sListeners.add(l);
    }

    public static void removeReloadListener(ReloadListener l) {
        sListeners.remove(l);
    }

    private static void fireReload(String name) {
        for (ReloadListener l : sListeners) {
            try {
                l.onProfileSaved(name);
            } catch (Throwable t) {
                NativeLog.w("Mac.apk.KeyBind", "reload listener failed: " + t);
            }
        }
    }

    // ---- import / export ---------------------------------------------------

    /** File name an exported profile gets: sanitised name + {@code .droidmac-keys.json}. */
    public static String exportFileName(String name) {
        return sanitize(name == null ? "" : name) + EXPORT_SUFFIX;
    }

    /** Write a saved profile into {@code dir} as {@code <name>.droidmac-keys.json}.
     *  Returns the file, or null if the profile is missing or the write failed. */
    public static File exportProfile(String name, File dir) {
        if (name == null || dir == null) return null;
        Profile p = load(name);
        if (p == null) return null;
        try {
            if (!dir.isDirectory() && !dir.mkdirs()) return null;
            File dest = new File(dir, exportFileName(p.name));
            try (FileOutputStream fos = new FileOutputStream(dest)) {
                fos.write(toJson(p).toString(2).getBytes(StandardCharsets.UTF_8));
            }
            return dest;
        } catch (Throwable t) {
            NativeLog.w("Mac.apk.KeyBind", "export(" + name + ") failed: " + t);
            return null;
        }
    }

    /** Import a {@code .droidmac-keys.json} file and save it under the name it
     *  carries (overwriting a same-named profile). Returns the saved name, or
     *  null if the file is not a profile. */
    public static String importProfile(File file) {
        if (file == null || !file.isFile() || !file.getName().endsWith(EXPORT_SUFFIX)) return null;
        try {
            String base = file.getName();
            Profile p = parse(new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8),
                              base.substring(0, base.length() - EXPORT_SUFFIX.length()));
            if (p.name == null || p.name.isEmpty()) return null;
            return save(p) ? p.name : null;
        } catch (Throwable t) {
            NativeLog.w("Mac.apk.KeyBind", "import(" + file + ") failed: " + t);
            return null;
        }
    }

    // ---- active profile ----------------------------------------------------

    private static volatile Profile sActive;

    /** The profile currently driving key injection, or null when bindings are
     *  off. Read on every key event, so it is a plain volatile read. */
    public static Profile active() { return sActive; }

    /** Name of the active profile, or null. Used by the Controls menu to put
     *  the checkmark on the right row without duplicating selection state. */
    public static String activeName() {
        Profile p = sActive;
        return p == null ? null : p.name;
    }

    public static void setActive(Profile p) {
        sActive = p;
        fireActive(p);
        try {
            NativeLog.i("Mac.apk.KeyBind", "active profile -> "
                + (p == null ? "(none)" : p.name + " (" + p.bindings.size() + " bindings)"));
        } catch (UnsatisfiedLinkError noNativeLog) {
            // bare host JVM (unit tests): the native log sink is not loaded
        }
    }

    /** Told whenever the active profile is set (activation, switch, deactivation
     *  with null, or a save of the active profile). Drives the gamepad mapping
     *  and the control rebuild. */
    public interface ActiveListener {
        void onActiveChanged(Profile active);
    }

    private static final List<ActiveListener> sActiveListeners = new CopyOnWriteArrayList<>();

    public static void addActiveListener(ActiveListener l) {
        if (l != null && !sActiveListeners.contains(l)) sActiveListeners.add(l);
    }

    public static void removeActiveListener(ActiveListener l) {
        sActiveListeners.remove(l);
    }

    private static void fireActive(Profile p) {
        for (ActiveListener l : sActiveListeners) {
            try {
                l.onActiveChanged(p);
            } catch (Throwable t) {
                try {
                    NativeLog.w("Mac.apk.KeyBind", "active listener failed: " + t);
                } catch (UnsatisfiedLinkError noNativeLog) {
                    System.err.println("[KeyBind] active listener failed: " + t);
                }
            }
        }
    }

    /** Select by name; null or an unknown name turns bindings off. */
    public static boolean setActiveByName(String name) {
        // A profile decides what a recorded key becomes on replay (keys derive
        // into touches in doDispatchKey): note the switch (InputRecorder).
        if (InputRecorder.ON)
            InputRecorder.unrecorded("key-binding profile -> " + (name == null ? "(none)" : name));
        if (name == null) { setActive(null); return true; }
        Profile p = load(name);
        if (p == null) return false;
        setActive(p);
        return true;
    }

    /** The Controls menu's pick: "None" (null) or a profile. The menu is ONE
     *  group of input modes -- None, Arrow Keys as D-pad, Tilt Control, Space
     *  Bar Taps Center, each profile -- and only one can be on (owner,
     *  2026-10-02: more than one checked "cannot be so"), so a pick here
     *  switches the other modes off. Kept
     *  apart from setActiveByName, which boot and the harness call and which
     *  must not rewrite the remembered Tilt / Arrow-pad choices. */
    public static boolean selectFromMenu(String name) {
        if (TiltControl.isEnabled()) TiltControl.setEnabled(false);
        if (ArrowPad.isEnabled()) ArrowPad.setEnabled(false);
        if (SpaceTap.isEnabled()) SpaceTap.setEnabled(false);
        return setActiveByName(name);
    }

    /**
     * Pick a profile for the package being launched: an exact package match
     * wins, otherwise nothing is activated. Deliberately does NOT fall back to
     * "the first profile on disk" -- silently applying someone else's bindings
     * to an unrelated game would look like broken input, which is exactly the
     * class of bug this session spent its time on.
     */
    public static void autoSelectForPackage(String pkg) {
        if (pkg == null) return;
        for (String n : list()) {
            Profile p = load(n);
            if (p != null && pkg.equals(p.packageName)) { setActive(p); return; }
        }
    }

    // ---- built-in default --------------------------------------------------

    /**
     * v1.0.833: the built-in Hill Climb Racing profile was REMOVED, and with it
     * the seeding that wrote it to disk on first boot.
     *
     * The MECHANISM here is generic and stays: a profile is user data on disk
     * carrying its own `packageName`, and {@link #autoSelectForPackage} matches
     * whatever the user authored. What had to go is the runtime SHIPPING an
     * entry for one specific app -- `new Profile("HCR", "com.fingersoft.hillclimb", ...)`
     * hardcoded that package name plus tap coordinates measured off Hill Climb
     * Racing's gameplay screen, installed it unasked, and auto-activated it on
     * launch. That is app-specific code in the shipped runtime, which the
     * project forbids outright ("No app-specific code... or any package-name
     * branch anywhere in the codebase"); a convenience default does not qualify
     * for the narrow temporary-diagnostic exception.
     *
     * The capability is unchanged for users: authoring a profile with
     * `"package": "com.fingersoft.hillclimb"` and the same two bindings
     * reproduces the old behaviour exactly. The bindings it used, for anyone
     * recreating it, were KEYCODE_DPAD_LEFT -> (0.111, 0.795) "Brake" and
     * KEYCODE_DPAD_RIGHT -> (0.889, 0.795) "Gas"; full derivation of those
     * coordinates is in the v1.0.826 entry in changelog.md.
     */
    public static void installDefaultsIfAbsent() {
        // v1.0.1034: Mac.apk now DOES ship profiles. They live as classpath
        // resources under com/macapk/loader/keybinds/ inside macapk-loader.jar,
        // which is already a member of RuntimeInstall.payload -- so they reach
        // an INSTALLED app (which execs the staged runtime, not the bundle)
        // without a payload change. Shipping them as a loose file next to the
        // jar would have needed one, and forgetting that is the exact
        // two-execution-surfaces trap that has bitten this project repeatedly.
        //
        // WHY THIS EXISTS: a profile authored on one machine lives only in that
        // user's Application Support dir. HCR's gas/brake bindings sat there for
        // a month and reached nobody -- Hill Climb Racing ran on a second Mac
        // with no keyboard controls at all (owner, 2026-08-23).
        //
        // IfAbsent, never overwrite: a user who has tuned a profile keeps their
        // version. The consequence, accepted: deleting a shipped profile
        // restores it on the next launch. Renaming it does not.
        for (String name : bundledProfileNames()) {
            File dest = profileFile(stripJson(name));
            if (dest.exists()) continue;
            byte[] data = readBundled(name);
            if (data == null) continue;
            try {
                File dir = profilesDir();
                if (!dir.isDirectory() && !dir.mkdirs()) {
                    NativeLog.w("Mac.apk.KeyBind", "cannot create " + dir);
                    return;
                }
                try (FileOutputStream out = new FileOutputStream(dest)) {
                    out.write(data);
                }
                NativeLog.i("Mac.apk.KeyBind", "installed shipped profile " + name);
            } catch (IOException e) {
                NativeLog.w("Mac.apk.KeyBind",
                            "could not install " + name + ": " + e);
            }
        }
    }

    /** Filenames listed in the shipped index, or empty when none ship. */
    private static List<String> bundledProfileNames() {
        List<String> out = new ArrayList<>();
        byte[] idx = readBundled("index.txt");
        if (idx == null) return out;
        for (String line : new String(idx, StandardCharsets.UTF_8).split("\n")) {
            String t = line.trim();
            if (t.isEmpty() || t.startsWith("#")) continue;
            out.add(t);
        }
        return out;
    }

    private static byte[] readBundled(String name) {
        try (java.io.InputStream in = KeyBindProfiles.class
                .getResourceAsStream("keybinds/" + name)) {
            if (in == null) return null;
            java.io.ByteArrayOutputStream buf = new java.io.ByteArrayOutputStream();
            byte[] chunk = new byte[4096];
            int n;
            while ((n = in.read(chunk)) > 0) buf.write(chunk, 0, n);
            return buf.toByteArray();
        } catch (IOException e) {
            return null;
        }
    }

    private static String stripJson(String name) {
        return name.endsWith(".json") ? name.substring(0, name.length() - 5) : name;
    }
}
