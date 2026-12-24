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

    private static List<Event> sCapture;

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
        if (got == null || got.isEmpty()) return null;
        return new Macro(name, rebase(got), 1, 1.0, NO_KEY);
    }

    private static void capture(long ms, String body) {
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
        if (!sPlaying.compareAndSet(false, true)) return false;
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

    private static void run(Macro m, Sink sink, Clock clock, Runnable onDone) {
        try {
            final long span = scaled(m.durationMs(), m.speed);
            long base = 0L;
            for (int i = 0; !sStop && (m.loops == LOOP_FOREVER || i < m.loops); i++) {
                for (Event e : m.events) {
                    if (sStop) break;
                    clock.sleepUntil(base + scaled(e.atMs, m.speed));
                    if (sStop) break;
                    sink.dispatch(e.line);
                }
                base += span;
            }
        } catch (InterruptedException ie) {
            Thread.currentThread().interrupt();
        } catch (RuntimeException ex) {
            NativeLog.w(TAG, "macro '" + m.name + "' aborted: " + ex);
        } finally {
            sThread = null;
            sPlaying.set(false);
            if (onDone != null) {
                try { onDone.run(); }
                catch (RuntimeException ex) { NativeLog.w(TAG, "macro onDone failed: " + ex); }
            }
        }
    }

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
