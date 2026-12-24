package com.macapk.loader;

import java.io.File;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.List;
import java.util.regex.Pattern;

/**
 * P5-ANR-SHEET (AC-35) independent host gate. Contract: after a 5 s main-thread stall the
 * watchdog writes ANR_yyyyMMdd-HHmmss_pid<pid>.txt into the logs dir and shows the sheet;
 * a stall below 5 s does neither; recovery after a show dismisses; MACAPK_ANR_SHEET=0
 * (a null sheet at the seam) keeps the dump but shows no sheet.
 */
public final class AnrSheetIndependentTest {
    private static final long BELOW_NS = 4_000_000_000L;
    private static final long STALLED_NS = 6_000_000_000L;
    private static int failures;

    private static void check(boolean ok, String what) {
        System.out.println((ok ? "PASS " : "FAIL ") + what);
        if (!ok) failures++;
    }

    static final class FakeSheet implements AnrWatchdog.Sheet {
        final List<String> events = new ArrayList<>();
        @Override public void show(String dumpPath) { events.add("show"); }
        @Override public void dismiss() { events.add("dismiss"); }
    }

    private static File[] anrFiles(File dir) {
        File[] f = dir.listFiles((d, n) -> n.startsWith("ANR_"));
        return f == null ? new File[0] : f;
    }

    public static void main(String[] args) throws Exception {
        File root = new File(args[0]);
        List<String> log = new ArrayList<>();

        // Stall past the threshold: one show, one correctly named dump with a main-thread stack.
        File d1 = Files.createTempDirectory(root.toPath(), "stall").toFile();
        FakeSheet s1 = new FakeSheet();
        AnrWatchdog.step(STALLED_NS, new AnrWatchdog.Stall(), d1, s1, log::add);
        File[] f1 = anrFiles(d1);
        check(s1.events.size() == 1 && s1.events.get(0).equals("show"), "stall past 5 s shows the sheet exactly once");
        check(f1.length == 1, "stall past 5 s writes exactly one dump file");
        String pat = "ANR_\\d{8}-\\d{6}_pid" + ProcessHandle.current().pid() + "\\.txt";
        check(f1.length == 1 && Pattern.matches(pat, f1[0].getName()), "dump is named ANR_<yyyyMMdd-HHmmss>_pid<pid>.txt");
        String body = f1.length == 1 ? Files.readString(f1[0].toPath()) : "";
        check(body.contains("main") && body.contains("AnrSheetIndependentTest.main"),
            "dump contains the main thread's stack");

        // Stall below the threshold: nothing.
        File d2 = Files.createTempDirectory(root.toPath(), "below").toFile();
        FakeSheet s2 = new FakeSheet();
        AnrWatchdog.step(BELOW_NS, new AnrWatchdog.Stall(), d2, s2, log::add);
        check(s2.events.isEmpty() && anrFiles(d2).length == 0, "stall below 5 s shows no sheet and writes no dump");

        // Recovery after a show dismisses.
        File d3 = Files.createTempDirectory(root.toPath(), "recover").toFile();
        FakeSheet s3 = new FakeSheet();
        AnrWatchdog.Stall st3 = new AnrWatchdog.Stall();
        AnrWatchdog.step(STALLED_NS, st3, d3, s3, log::add);
        AnrWatchdog.step(0, st3, d3, s3, log::add);
        check(s3.events.size() == 2 && s3.events.get(1).equals("dismiss"), "recovery after a show dismisses the sheet");

        // MACAPK_ANR_SHEET=0 seam: null sheet keeps the dump.
        File d4 = Files.createTempDirectory(root.toPath(), "nosheet").toFile();
        AnrWatchdog.step(STALLED_NS, new AnrWatchdog.Stall(), d4, null, log::add);
        check(anrFiles(d4).length == 1, "no sheet (MACAPK_ANR_SHEET=0) still writes the dump");

        System.exit(failures == 0 ? 0 : 1);
    }
}
