package com.macapk.loader;

import java.io.File;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.List;

/** P5-ANR-SHEET host gate: a stalled main thread raises the sheet and saves the dump; recovery lowers it. */
public final class AnrSheetTest {
    private static final long STALLED_NS = 6_000_000_000L;
    private static int failures;

    private static void check(boolean ok, String what) {
        System.out.println((ok ? "PASS " : "FAIL ") + what);
        if (!ok) failures++;
    }

    static final class FakeSheet implements AnrWatchdog.Sheet {
        final List<String> events = new ArrayList<>();
        @Override public void show(String dumpPath) { events.add("show:" + dumpPath); }
        @Override public void dismiss() { events.add("dismiss"); }
    }

    public static void main(String[] args) throws Exception {
        File dir = new File(args[0]);
        FakeSheet sheet = new FakeSheet();
        AnrWatchdog.Stall st = new AnrWatchdog.Stall();
        List<String> log = new ArrayList<>();

        AnrWatchdog.step(1_000_000_000L, st, dir, sheet, log::add);
        check(sheet.events.isEmpty(), "a responsive main thread raises no sheet");

        AnrWatchdog.step(STALLED_NS, st, dir, sheet, log::add);
        check(sheet.events.size() == 1 && sheet.events.get(0).startsWith("show:" + dir.getAbsolutePath()),
            "a 6 s stall shows the sheet, pointing into the logs dir");
        File[] dumps = dir.listFiles((d, n) -> n.startsWith("ANR_") && n.endsWith(".txt"));
        check(dumps != null && dumps.length == 1, "exactly one ANR dump file exists in the logs dir");
        String body = dumps != null && dumps.length == 1 ? Files.readString(dumps[0].toPath()) : "";
        check(body.contains("main thread has not answered") && body.contains("end of ANR thread dump"),
            "the dump file holds the all-thread report");

        AnrWatchdog.step(STALLED_NS + 2_000_000_000L, st, dir, sheet, log::add);
        check(sheet.events.size() == 1, "one sheet per stall, not one per check");

        AnrWatchdog.step(0, st, dir, sheet, log::add);
        check(sheet.events.size() == 2 && sheet.events.get(1).equals("dismiss"),
            "recovery dismisses the sheet (Wait resumes the app)");

        AnrWatchdog.step(STALLED_NS, st, dir, sheet, log::add);
        check(sheet.events.size() == 3, "the next stall gets its own sheet");

        File dir2 = Files.createTempDirectory(dir.toPath(), "nosheet").toFile();
        AnrWatchdog.Stall st2 = new AnrWatchdog.Stall();
        AnrWatchdog.step(STALLED_NS, st2, dir2, null, log::add);
        File[] d2 = dir2.listFiles((d, n) -> n.startsWith("ANR_"));
        check(d2 != null && d2.length == 1 && !st2.sheetUp, "sheet disabled still saves the dump");

        File blocker = new File(dir, "blocker");
        Files.writeString(blocker.toPath(), "x");
        AnrWatchdog.step(STALLED_NS, new AnrWatchdog.Stall(), new File(blocker, "sub"), new FakeSheet(), log::add);
        check(log.stream().anyMatch(l -> l.contains("could not save the ANR dump")),
            "an unwritable logs dir is logged, not swallowed");
        System.exit(failures == 0 ? 0 : 1);
    }
}
