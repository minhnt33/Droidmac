// AnrWatchdog -- Mac.apk's stand-in for Android's ANR traces.
//
// On a device, when an app's main thread stops answering for about 5 seconds,
// the system records an ANR ("Application Not Responding") and dumps every
// thread's stack (/data/anr/traces.txt), which is how a frozen app gets
// diagnosed after the fact. Mac.apk had no equivalent: a frozen window left
// only what the app chose to log.
//
// WHY IT WAS NEEDED (2026-11-13, Signal 8.35.2 video call): the window froze
// with the main thread waiting on a lock inside WebRTC's EglRenderer, and the
// app's own DeadlockDetector printed only threads in the Java BLOCKED state --
// not the thread holding the lock, which was running or waiting in native
// code, so the cause could not be read from the log.
//
// HOW: a daemon thread posts a no-op to the main Looper every 2 seconds. If a
// post has not run after STALL_MS, every live thread's state, stack and locks
// go to the log (as warnings, tag Mac.apk.ANR): the lock each blocked thread
// waits for and which thread owns it, and the locks each thread holds, so the
// holder can be read straight off the dump. Once per stall; the next stall is
// reported only after the main thread has recovered, and at most MAX_DUMPS per
// process. Time is System.nanoTime (mach_absolute_time on macOS), which stops
// while the Mac sleeps, so waking from sleep is not mistaken for a stall. It
// reads nothing private and changes nothing the app can observe: the posted
// no-op is invisible, and a healthy main thread pays one empty message every
// 2 seconds. MACAPK_ANR_WATCHDOG=0 turns it off.
//
// SHEET (P5-ANR-SHEET): the same report is also written to a file in the logs
// directory (ANR_<time>_pid<pid>.txt, next to the hs_err dumps) and a native
// "App Not Responding" sheet with Wait / Close is shown over the window (see
// cocoa_bridge.mm, MacApkAnrSheet). Wait just dismisses it; Close takes the
// normal clean quit. The sheet is dismissed by itself if the main thread
// recovers. MACAPK_ANR_SHEET=0 keeps the dump but shows no sheet.
// MACAPK_ANR_DEBUG_STALL_MS=<ms> blocks the main thread once for that long
// (a debug hook to provoke the stall on purpose).
package com.macapk.loader;

import android.os.Handler;
import android.os.Looper;

import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Date;
import java.util.List;
import java.util.Locale;
import java.util.function.Consumer;
import java.lang.management.LockInfo;
import java.lang.management.ManagementFactory;
import java.lang.management.MonitorInfo;
import java.lang.management.ThreadInfo;
import java.lang.management.RuntimeMXBean;
import java.util.concurrent.atomic.AtomicLong;

final class AnrWatchdog {
    private static final String TAG = "Mac.apk.ANR";
    private static final long CHECK_MS = 2_000;
    private static final long STALL_NS = 5_000_000_000L;   // Android's input-dispatch ANR threshold
    private static final int MAX_DUMPS = 3;
    private static final int MAX_FRAMES = 40;

    private AnrWatchdog() {}

    /** The "not responding" sheet. Native in production; a fake in the host gate. */
    interface Sheet {
        void show(String dumpPath);
        void dismiss();
    }

    /** Bound in native_methods.cpp; both are non-blocking (the sheet lives on the AppKit thread). */
    private static native void nativeSheetShow(String dumpPath);
    private static native void nativeSheetDismiss();

    private static final Sheet NATIVE_SHEET = new Sheet() {
        @Override public void show(String dumpPath) { nativeSheetShow(dumpPath); }
        @Override public void dismiss() { nativeSheetDismiss(); }
    };

    /** What the watchdog remembers between checks. */
    static final class Stall {
        boolean reported;   // this stall already dumped
        boolean sheetUp;
        int dumps;
    }

    static void start() {
        if ("0".equals(System.getenv("MACAPK_ANR_WATCHDOG"))) return;
        Thread t = new Thread(AnrWatchdog::run, "macapk-anr-watchdog");
        t.setDaemon(true);
        t.start();
    }

    private static void run() {
        try {
            // Never ask for the main Looper before the app's main thread exists:
            // Looper.getMainLooper() PINS the main thread to its first caller
            // (see Looper.macapkHasMainThread), and pinning it to this daemon
            // made Signal's Application.onCreate fail its main-thread check
            // ("Method addObserver must be called on the main thread") on
            // launches where the watchdog won the race (2026-11-13).
            while (!Looper.macapkHasMainThread()) Thread.sleep(CHECK_MS);
            Handler handler = new Handler(Looper.getMainLooper());
            long debugStallMs = debugStallMs();
            if (debugStallMs > 0) {
                handler.post(() -> {
                    try { Thread.sleep(debugStallMs); } catch (InterruptedException ignored) { }
                });
            }
            AtomicLong lastRun = new AtomicLong(System.nanoTime());
            Stall st = new Stall();
            Sheet sheet = "0".equals(System.getenv("MACAPK_ANR_SHEET")) ? null : NATIVE_SHEET;
            File logsDir = logsDirectory();
            while (st.dumps < MAX_DUMPS || st.sheetUp) {
                handler.post(() -> lastRun.set(System.nanoTime()));
                Thread.sleep(CHECK_MS);
                step(System.nanoTime() - lastRun.get(), st, logsDir, sheet,
                    line -> NativeLog.w(TAG, line));
            }
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        } catch (Throwable t) {
            NativeLog.w(TAG, "watchdog stopped: " + t);
        }
    }

    /**
     * One watchdog decision for a main thread that has not answered for
     * stalledNs. A first stall report dumps (log + file) and raises the sheet;
     * a recovery lowers it and re-arms. Package-private so the host gate drives
     * it with a fake sheet and a temp logs directory.
     */
    static void step(long stalledNs, Stall st, File logsDir, Sheet sheet, Consumer<String> log) {
        if (stalledNs < STALL_NS) {
            st.reported = false;   // recovered: the next stall gets its own report
            if (st.sheetUp) {
                st.sheetUp = false;
                if (sheet != null) sheet.dismiss();
            }
        } else if (!st.reported && st.dumps < MAX_DUMPS) {
            st.reported = true;
            st.dumps++;
            List<String> lines = dumpAllThreads(stalledNs / 1_000_000);
            for (String l : lines) log.accept(l);
            File f = writeDump(logsDir, lines, log);
            if (sheet != null) {
                st.sheetUp = true;
                sheet.show(f == null ? "" : f.getAbsolutePath());
            }
        }
    }

    private static long debugStallMs() {
        String v = System.getenv("MACAPK_ANR_DEBUG_STALL_MS");
        if (v == null || v.isEmpty()) return 0;
        try {
            return Math.max(0, Long.parseLong(v.trim()));
        } catch (NumberFormatException e) {
            return 0;
        }
    }

    /**
     * The directory main.cpp already aims -XX:ErrorFile at (a repo logs/ or
     * ~/Library/Logs/macapk), so the ANR dump sits beside the hs_err dumps.
     */
    static File logsDirectory() {
        try {
            RuntimeMXBean rt = ManagementFactory.getRuntimeMXBean();
            for (String a : rt.getInputArguments()) {
                if (a.startsWith("-XX:ErrorFile=")) {
                    File parent = new File(a.substring("-XX:ErrorFile=".length())).getParentFile();
                    if (parent != null) return parent;
                }
            }
        } catch (RuntimeException e) {
            NativeLog.w(TAG, "could not read JVM arguments: " + e);
        }
        String home = System.getProperty("user.home");
        return new File(home == null || home.isEmpty() ? "." : home, "Library/Logs/macapk");
    }

    private static File writeDump(File dir, List<String> lines, Consumer<String> log) {
        if (dir == null) return null;
        try {
            Files.createDirectories(dir.toPath());
            String stamp = new SimpleDateFormat("yyyyMMdd-HHmmss", Locale.ROOT).format(new Date());
            File f = new File(dir, "ANR_" + stamp + "_pid" + ProcessHandle.current().pid() + ".txt");
            Files.write(f.toPath(), lines, StandardCharsets.UTF_8);
            log.accept("ANR thread dump saved to " + f);
            return f;
        } catch (IOException | RuntimeException e) {
            log.accept("could not save the ANR dump under " + dir + ": " + e);
            return null;
        }
    }

    private static List<String> dumpAllThreads(long stalledMs) {
        List<String> out = new ArrayList<>();
        out.add("=== main thread has not answered for " + stalledMs
            + " ms (Android would report an ANR). All threads follow. ===");
        // dumpAllThreads(true, true): with each thread's held monitors and
        // java.util.concurrent locks. ThreadInfo.toString() stops at 8 frames,
        // so the frames are printed here.
        for (ThreadInfo t : ManagementFactory.getThreadMXBean().dumpAllThreads(true, true)) {
            StringBuilder head = new StringBuilder("thread \"").append(t.getThreadName())
                .append("\" id=").append(t.getThreadId()).append(" state=").append(t.getThreadState());
            if (t.isInNative()) head.append(" (in native code)");
            if (t.getLockName() != null) {
                head.append(" waiting for ").append(t.getLockName());
                if (t.getLockOwnerName() != null) {
                    head.append(" held by \"").append(t.getLockOwnerName()).append('"');
                }
            }
            out.add(head.toString());
            StackTraceElement[] frames = t.getStackTrace();
            MonitorInfo[] held = t.getLockedMonitors();
            for (int i = 0; i < Math.min(frames.length, MAX_FRAMES); i++) {
                out.add("    at " + frames[i]);
                for (MonitorInfo m : held) {
                    if (m.getLockedStackDepth() == i) out.add("      - holds " + m);
                }
            }
            for (LockInfo l : t.getLockedSynchronizers()) {
                out.add("    holds " + l);
            }
        }
        out.add("=== end of ANR thread dump ===");
        return out;
    }
}
