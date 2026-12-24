package com.macapk.loader;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.atomic.AtomicBoolean;

/** MACROS: record a hand session, store it, play it back with a loop count, a speed
 *  multiplier and a bindable key.
 *
 *  RECORD. Rides InputRecorder's line tap, so it needs the recorder ON (the same
 *  switch that guards its hook sites); with it OFF startRecording() returns false.
 *  Only the host-input verbs `ptr` / `keyev` / `mptr` are kept, with their `+<ms>`
 *  offsets rebased so the first event is at 0. Nothing is captured while a macro
 *  plays, so a replay never re-records itself.
 *
 *  PLAY. One macro at a time (play() while playing returns false, and the bound
 *  key is swallowed by keyGate()). A daemon scheduler thread -- never the main
 *  looper, never the AppKit thread -- sleeps to each event's SCALED time
 *  (offset / speed, measured from the run start, so sleep jitter does not
 *  accumulate) and hands the line to the Sink, which in production is the SAME
 *  inject-line entry a recording replay uses.
 *
 *  LOCK ORDER (outermost first): synchronized(TouchDispatcher.class) held state
 *  -> InputRecorder.class -> MacroPlayer.class. The recorder calls the tap while
 *  holding InputRecorder.class (itself reached from TouchDispatcher hooks), so the
 *  tap takes only MacroPlayer.class, a LEAF lock. The scheduler thread holds NO
 *  MacroPlayer lock while it sleeps or calls the Sink (which takes
 *  TouchDispatcher.class); the playing flag is a lock-free CAS for that reason. */
public final class MacroPlayer {
    private MacroPlayer() {}

    private static final String TAG = "Mac.apk.Macro";
    static final int FORMAT = 1;
    static final int LOOP_FOREVER = 0;
    static final int MAX_LOOPS = 9999;
    static final double MIN_SPEED = 0.1, MAX_SPEED = 10.0;
    static final int NO_KEY = 0;

    /** One recorded host-input line, `atMs` after the macro's first event. */
    static final class Event {
        final long atMs;
        final String line;
        Event(long atMs, String line) { this.atMs = atMs; this.line = line; }
    }

    /** An immutable macro. Loop and speed are play settings stored with it. */
    static final class Macro {
        final String name;
        final List<Event> events;
        final int loops;
        final double speed;
        final int bindKey;

        Macro(String name, List<Event> events, int loops, double speed, int bindKey) {
            this.name = sanitizeName(name);
            this.events = Collections.unmodifiableList(new ArrayList<>(events));
            this.loops = clampLoops(loops);
            this.speed = clampSpeed(speed);
            this.bindKey = bindKey;
        }

        Macro with(int newLoops, double newSpeed, int newBindKey) {
            return new Macro(name, events, newLoops, newSpeed, newBindKey);
        }

        /** Offset of the last event, unscaled. */
        long durationMs() { return events.isEmpty() ? 0L : events.get(events.size() - 1).atMs; }
    }

    /** Where macro lines go. Production: TouchDispatcher's inject-line entry. */
    interface Sink { void dispatch(String line) throws InterruptedException; }

    /** Blocks until `ms` after the run start. Injectable so a host test is instant. */
    interface Clock { void sleepUntil(long ms) throws InterruptedException; }

    // ---- state: playing is lock-free; the capture buffer is guarded by MacroPlayer.class ----

    private static final AtomicBoolean sPlaying = new AtomicBoolean();
    private static volatile boolean sStop;
    private static volatile Thread sThread;

    static List<Event> sCapture;  // package-private: tests arm a capture without the recorder env switch

    static double clampSpeed(double s) {
        if (Double.isNaN(s) || s <= 0) return 1.0;
        return Math.max(MIN_SPEED, Math.min(MAX_SPEED, s));
    }

    static int clampLoops(int n) {
        return n < 0 ? 1 : Math.min(n, MAX_LOOPS);
    }

    /** A macro event offset as played: ms / speed, rounded. */
    static long scaled(long ms, double speed) {
        return Math.round(ms / clampSpeed(speed));
    }

    static boolean isPlaying() { return sPlaying.get(); }

    // ---- record ----

    /** Begin capturing. False when the recorder is OFF or a capture/playback is already running. */
    static boolean startRecording() {
        if (!InputRecorder.ON || sPlaying.get()) return false;
        synchronized (MacroPlayer.class) {
            if (sCapture != null) return false;
            sCapture = new ArrayList<>();
        }
        InputRecorder.setTap(MacroPlayer::capture);
        return true;
    }

    /** Stop capturing and return the macro, or null when nothing was captured / not recording. */
    static Macro stopRecording(String name) {
        InputRecorder.setTap(null);
        final List<Event> got;
        synchronized (MacroPlayer.class) {
            got = sCapture;
            sCapture = null;
        }
        if (got == null) return null;
        trimStopKeys(got);
        if (got.isEmpty()) return null;
        return new Macro(name, rebase(got), 1, 1.0, NO_KEY);
    }

    private static final int KEYCODE_SHIFT_LEFT = 59, KEYCODE_SHIFT_RIGHT = 60, KEYCODE_F1 = 131;

    /** The Shift+F1 that ends a recording reaches the recorder as a Shift DOWN (flagsChanged)
     *  whose UP lands after capture stopped, and possibly the F1 itself. Drop those trailing
     *  stop-key events so a replay never ends with Shift held. */
    private static void trimStopKeys(List<Event> evs) {
        while (!evs.isEmpty()) {
            final String[] p = evs.get(evs.size() - 1).line.split("\\s+");
            if (p.length < 3 || !p[0].equals("keyev")) return;
            final int code;
            try { code = Integer.parseInt(p[2]); } catch (NumberFormatException e) { return; }
            if (code != KEYCODE_SHIFT_LEFT && code != KEYCODE_SHIFT_RIGHT && code != KEYCODE_F1) return;
            evs.remove(evs.size() - 1);
        }
    }

    static void capture(long ms, String body) {
        if (sPlaying.get() || !isHostInputLine(body)) return;
        synchronized (MacroPlayer.class) {
            if (sCapture != null) sCapture.add(new Event(ms, body));
        }
    }

    static boolean isHostInputLine(String body) {
        return body.startsWith("ptr ") || body.startsWith("keyev ") || body.startsWith("mptr ");
    }

    private static List<Event> rebase(List<Event> in) {
        final long t0 = in.get(0).atMs;
        final List<Event> out = new ArrayList<>(in.size());
        for (Event e : in) out.add(new Event(Math.max(0L, e.atMs - t0), e.line));
        return out;
    }

    // ---- play ----

    /** Start playing on the scheduler thread. False (and nothing runs) when a macro is
     *  already playing or there is nothing to play. `onDone` runs on the scheduler thread
     *  after the last event, a stop() or a sink failure, once the playing flag is cleared. */
    static boolean play(Macro m, Sink sink, Clock clock, Runnable onDone) {
        if (m == null || m.events.isEmpty() || sink == null || clock == null) return false;
        synchronized (MacroPlayer.class) {
            if (sCapture != null) return false;
            if (!sPlaying.compareAndSet(false, true)) return false;
        }
        sStop = false;
        final Thread th = new Thread(() -> run(m, sink, clock, onDone), "macapk-macro");
        th.setDaemon(true);
        sThread = th;
        th.start();
        return true;
    }

    /** Production entry: the inject-line path a recording replay uses, real time. */
    static boolean play(Macro m, Runnable onDone) {
        return play(m, MacroPlayer::injectLine, realClock(), onDone);
    }

    private static void injectLine(String line) throws InterruptedException {
        TouchDispatcher.macapkDispatchInjectLine(line);
    }

    private static Clock realClock() {
        final long t0 = System.nanoTime();
        return ms -> {
            final long wait = ms - (System.nanoTime() - t0) / 1_000_000L;
            if (wait > 0) Thread.sleep(wait);
        };
    }

    static void stop() {
        sStop = true;
        final Thread th = sThread;
        if (th != null) th.interrupt();
    }

    /** Tracks which pointers the macro has left down, so a stop mid-gesture can lift them. */
    private static final class OpenPointers {
        private String ptr;   // last `ptr` line while a single pointer is down
        private String mptr;  // last `mptr` line while a multi-pointer gesture is down
        private final java.util.Map<String, String> keys = new java.util.LinkedHashMap<>(); // keyCode -> UP line

        void saw(String line) {
            final String[] p = line.split("\\s+");
            if (p.length < 2) return;
            if (p[0].equals("keyev")) {
                if (p.length >= 5 && p[1].equals("0")) keys.put(p[2], "keyev 1 " + p[2] + " " + p[3] + " " + p[4]);
                else if (p.length >= 3 && p[1].equals("1")) keys.remove(p[2]);
                return;
            }
            final boolean lifted = p[1].equals("1") || p[1].equals("3");
            if (p[0].equals("ptr")) ptr = lifted ? null : line;
            else if (p[0].equals("mptr")) mptr = lifted ? null : line;
        }

        /** Lines that end every open gesture: `ptr` UP at the last position, `mptr` CANCEL. */
        List<String> liftLines() {
            final List<String> out = new ArrayList<>(2);
            out.addAll(keys.values());
            if (ptr != null) {
                final String[] p = ptr.split("\\s+");
                if (p.length >= 4) out.add("ptr 1 " + p[2] + " " + p[3]);
            }
            if (mptr != null) {
                final String[] p = mptr.split("\\s+", 3);
                if (p.length >= 3) out.add("mptr 3 " + p[2]);
            }
            return out;
        }
    }

    private static void run(Macro m, Sink sink, Clock clock, Runnable onDone) {
        final OpenPointers open = new OpenPointers();
        try {
            final long span = scaled(m.durationMs(), m.speed);
            long base = 0L;
            for (int i = 0; !sStop && (m.loops == LOOP_FOREVER || i < m.loops); i++) {
                for (Event e : m.events) {
                    if (sStop) break;
                    clock.sleepUntil(base + scaled(e.atMs, m.speed));
                    if (sStop) break;
                    sink.dispatch(e.line);
                    open.saw(e.line);
                }
                base += span;
            }
        } catch (InterruptedException ie) {
            Thread.currentThread().interrupt();
        } catch (RuntimeException ex) {
            NativeLog.w(TAG, "macro '" + m.name + "' aborted: " + ex);
        } finally {
            liftOpenPointers(open, sink, m);
            sThread = null;
            sPlaying.set(false);
            if (onDone != null) {
                try { onDone.run(); }
                catch (RuntimeException ex) { NativeLog.w(TAG, "macro onDone failed: " + ex); }
            }
        }
    }

    /** A stop (or an abort) can land between a DOWN and its UP; the guest would keep the
     *  finger down. The interrupt flag is cleared first so the sink can still run. */
    private static void liftOpenPointers(OpenPointers open, Sink sink, Macro m) {
        final List<String> lines = open.liftLines();
        if (lines.isEmpty()) return;
        Thread.interrupted();
        for (String ln : lines) {
            try { sink.dispatch(ln); }
            catch (InterruptedException | RuntimeException ex) {
                NativeLog.w(TAG, "macro '" + m.name + "' could not lift '" + ln + "': " + ex);
            }
        }
    }

    // ---- profile bridge: macros stored inline in a v2 profile's `controls` ----

    private static volatile List<Macro> sBound = Collections.emptyList();

    /** Build a Macro from a profile `{"type":"macro",...}` control; null for any other
     *  type or one with no events. Events are `[[ms,"line"],...]`. */
    static Macro fromControlJson(org.json.JSONObject o) {
        if (o == null || !"macro".equals(o.optString("type"))) return null;
        final org.json.JSONArray arr = o.optJSONArray("events");
        if (arr == null) return null;
        final List<Event> evs = new ArrayList<>();
        for (int i = 0; i < arr.length(); i++) {
            final org.json.JSONArray e = arr.optJSONArray(i);
            if (e == null || e.length() < 2) continue;
            final String line = e.optString(1, "");
            if (isHostInputLine(line)) evs.add(new Event(Math.max(0L, e.optLong(0, 0L)), line));
        }
        if (evs.isEmpty()) return null;
        return new Macro(o.optString("name", "macro"), evs, o.optInt("loops", 1),
            o.optDouble("speed", 1.0), o.optInt("key", NO_KEY));
    }

    /** Replace the bound-macro set (called whenever the active profile's controls load). */
    static void setBound(List<Macro> macros) {
        sBound = macros == null ? Collections.<Macro>emptyList() : new ArrayList<>(macros);
        resetHeld();
    }

    /** Forget which bound keys are down: after focus loss the key-up never arrives, and a
     *  stale entry would hide the next press edge. */
    static void resetHeld() {
        synchronized (sHeld) { sHeld.clear(); }
    }

    private static final java.util.Set<Integer> sHeld = new java.util.HashSet<>();

    /** Host key hook, reached from TouchDispatcher.macapkTapControlKey (doDispatchKey's
     *  key-binding slot, after the text-input exemptions): true when `keyCode` is a
     *  macro's bound key, consumed so it never also reaches the app. Only the press
     *  edge starts a run, so OS auto-repeat of a held key cannot restart one. */
    static boolean gateBound(int keyCode, boolean down) {
        if (keyCode == NO_KEY) return false;
        for (Macro m : sBound) {
            if (m.bindKey != keyCode) continue;
            boolean edge = false;
            synchronized (sHeld) {
                if (down) edge = sHeld.add(keyCode);
                else sHeld.remove(keyCode);
            }
            return keyGate(m, keyCode, edge, null);
        }
        return false;
    }

    /** UI: begin capturing a hand session. False when the recorder is off or busy. */
    public static boolean uiStartRecording() { return startRecording(); }

    /** UI: stop capturing; the macro's events as the profile JSON array, or null when empty. */
    public static String uiStopRecording() {
        final Macro m = stopRecording("macro");
        if (m == null) return null;
        final org.json.JSONArray arr = new org.json.JSONArray();
        for (Event e : m.events) arr.put(new org.json.JSONArray().put(e.atMs).put(e.line));
        return arr.toString();
    }

    /** UI: play a `{"type":"macro",...}` control now. False when it is empty or one is playing. */
    public static boolean uiPlay(String controlJson) {
        try {
            return play(fromControlJson(new org.json.JSONObject(controlJson)), null);
        } catch (org.json.JSONException e) {
            NativeLog.w(TAG, "uiPlay: bad macro json: " + e);
            return false;
        }
    }

    public static void uiStop() { stop(); }

    /** The host key gate. Returns true when `keyCode` is the macro's bound key and the
     *  event is CONSUMED here: pressed while idle it starts playback; pressed during
     *  playback it is ignored (no restart, no stop, no re-entry). False for any other key. */
    static boolean keyGate(Macro m, int keyCode, boolean down, Runnable onDone) {
        if (m == null || m.bindKey == NO_KEY || keyCode != m.bindKey) return false;
        if (down && !sPlaying.get()) play(m, onDone);
        return true;
    }

    // ---- store ----

    /** Text form: `macro 1 name=.. loops=.. speed=.. key=..`, then `+<ms> <line>` per event. */
    static String toText(Macro m) {
        final StringBuilder sb = new StringBuilder("macro ").append(FORMAT)
            .append(" name=").append(m.name)
            .append(" loops=").append(m.loops)
            .append(" speed=").append(String.format(Locale.ROOT, "%.3f", m.speed))
            .append(" key=").append(m.bindKey).append('\n');
        for (Event e : m.events) sb.append('+').append(e.atMs).append(' ').append(e.line).append('\n');
        return sb.toString();
    }

    /** Parse toText output; null when the header is missing or from another FORMAT.
     *  Malformed event lines are skipped. */
    static Macro fromText(String text) {
        final String[] lines = text.split("\n");
        if (lines.length == 0) return null;
        final String[] h = lines[0].trim().split("\\s+");
        if (h.length < 2 || !h[0].equals("macro") || !h[1].equals(String.valueOf(FORMAT))) return null;
        String name = "macro";
        int loops = 1, key = NO_KEY;
        double speed = 1.0;
        try {
            for (int i = 2; i < h.length; i++) {
                final int eq = h[i].indexOf('=');
                if (eq < 0) continue;
                final String v = h[i].substring(eq + 1);
                switch (h[i].substring(0, eq)) {
                    case "name": name = v; break;
                    case "loops": loops = Integer.parseInt(v); break;
                    case "speed": speed = Double.parseDouble(v); break;
                    case "key": key = Integer.parseInt(v); break;
                    default: break;
                }
            }
        } catch (NumberFormatException e) {
            return null;
        }
        final List<Event> evs = new ArrayList<>();
        for (int i = 1; i < lines.length; i++) {
            final String ln = lines[i].trim();
            final int sp = ln.indexOf(' ');
            if (sp < 2 || ln.charAt(0) != '+') continue;
            try { evs.add(new Event(Long.parseLong(ln.substring(1, sp)), ln.substring(sp + 1).trim())); }
            catch (NumberFormatException e) { continue; }
        }
        return new Macro(name, evs, loops, speed, key);
    }

    static void save(Macro m, Path file) throws IOException {
        Files.write(file, toText(m).getBytes(StandardCharsets.UTF_8));
    }

    static Macro load(Path file) throws IOException {
        return fromText(new String(Files.readAllBytes(file), StandardCharsets.UTF_8));
    }

    static String sanitizeName(String s) {
        final String t = s == null ? "" : s.replaceAll("[^A-Za-z0-9._-]", "_");
        return t.isEmpty() ? "macro" : t;
    }
}
