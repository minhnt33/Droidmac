package com.macapk.loader;

import java.io.File;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.stream.Collectors;
import java.util.stream.Stream;
import org.json.JSONArray;
import org.json.JSONObject;

/** Contract tests for P3-MACRO-UI (AC-26, AC-27) derived from the task contract only.
 *  Plain main(); the clock is injected so nothing depends on wall time. */
public final class MacroUiIndependentTest {
    private static int checks;

    private static void check(boolean ok, String what) {
        checks++;
        if (!ok) { System.out.println("FAIL: " + what); System.exit(1); }
    }

    private static JSONObject macroControl(int loops, double speed, int key) throws Exception {
        return new JSONObject("{\"type\":\"macro\",\"name\":\"m\",\"key\":" + key + ",\"loops\":" + loops
            + ",\"speed\":" + speed + ",\"events\":[[0,\"ptr 0 10 20\"],[100,\"ptr 1 10 20\"]]}");
    }

    private static String profile(JSONObject... controls) throws Exception {
        JSONArray arr = new JSONArray();
        for (JSONObject c : controls) arr.put(c);
        return new JSONObject().put("name", "MuiProf").put("version", 2)
            .put("bindings", new JSONArray()).put("controls", arr).toString();
    }

    private static Path profileFile(Path home) throws Exception {
        try (Stream<Path> s = Files.walk(home)) {
            List<Path> l = s.filter(p -> p.getFileName().toString().equals("MuiProf.json")).collect(Collectors.toList());
            check(l.size() == 1, "exactly one stored profile file, got " + l.size());
            return l.get(0);
        }
    }

    private static void awaitIdle() throws Exception {
        for (int i = 0; i < 500 && MacroPlayer.isPlaying(); i++) Thread.sleep(10);
        check(!MacroPlayer.isPlaying(), "player idle");
    }

    public static void main(String[] a) throws Exception {
        Path home = Files.createTempDirectory("mui-home");
        System.setProperty("user.home", home.toFile().getAbsolutePath());
        final List<String> saved = Collections.synchronizedList(new ArrayList<>());
        KeyBindProfiles.addReloadListener(saved::add);

        // (1) AC-26: loops 3 x 2 events saved through the editor entry, reloaded, played.
        {
            check(KeyBindProfiles.saveFromEditor(profile(macroControl(3, 1.0, 41))), "editor save accepted");
            check(saved.contains("MuiProf"), "reload listener told the saved name");
            KeyBindProfiles.Profile p = KeyBindProfiles.load("MuiProf");
            check(p != null && p.controls.size() == 1, "profile reloads with its macro control");
            MacroPlayer.Macro m = MacroPlayer.fromControlJson(p.controls.get(0));
            check(m != null && m.loops == 3 && m.events.size() == 2, "macro keeps loops and events");
            List<String> lines = Collections.synchronizedList(new ArrayList<>());
            CountDownLatch done = new CountDownLatch(1);
            check(MacroPlayer.play(m, lines::add, ms -> { }, done::countDown), "play starts");
            check(done.await(10, TimeUnit.SECONDS), "play finishes");
            check(lines.size() == 6, "3 loops x 2 events injected, got " + lines.size());
            check(lines.subList(0, 2).equals(lines.subList(2, 4)) && lines.subList(0, 2).equals(lines.subList(4, 6)), "each loop repeats");
        }
        // (2) loops 0 plays until stopped; stop ends it.
        {
            MacroPlayer.Macro m = MacroPlayer.fromControlJson(macroControl(0, 1.0, 0));
            AtomicInteger n = new AtomicInteger();
            CountDownLatch done = new CountDownLatch(1);
            check(MacroPlayer.play(m, l -> { if (n.incrementAndGet() == 40) MacroPlayer.uiStop(); }, ms -> { }, done::countDown), "play starts");
            check(done.await(10, TimeUnit.SECONDS), "stop ended the endless macro");
            check(n.get() >= 40, "ran past any finite loop count before stop, got " + n.get());
            awaitIdle();
        }
        // (3) speed 2 halves the intervals.
        {
            List<Long> slow = Collections.synchronizedList(new ArrayList<>());
            List<Long> fast = Collections.synchronizedList(new ArrayList<>());
            CountDownLatch d1 = new CountDownLatch(1), d2 = new CountDownLatch(1);
            MacroPlayer.play(MacroPlayer.fromControlJson(macroControl(1, 1.0, 0)), l -> { }, slow::add, d1::countDown);
            check(d1.await(10, TimeUnit.SECONDS), "1x done");
            MacroPlayer.play(MacroPlayer.fromControlJson(macroControl(1, 2.0, 0)), l -> { }, fast::add, d2::countDown);
            check(d2.await(10, TimeUnit.SECONDS), "2x done");
            check(slow.get(1) - slow.get(0) == 100, "1x interval is 100, got " + slow);
            check(fast.get(1) - fast.get(0) == 50, "2x interval is 50, got " + fast);
            awaitIdle();
        }
        // (4) stop mid-gesture lifts every pointer still down.
        {
            List<MacroPlayer.Event> ev = Arrays.asList(
                new MacroPlayer.Event(0, "ptr 0 10 20"), new MacroPlayer.Event(10, "mptr 5 1 0:1:2:1:3:4"),
                new MacroPlayer.Event(20, "ptr 2 11 21"), new MacroPlayer.Event(30, "ptr 1 11 21"));
            List<String> lines = Collections.synchronizedList(new ArrayList<>());
            CountDownLatch done = new CountDownLatch(1);
            MacroPlayer.play(new MacroPlayer.Macro("g", ev, 1, 1.0, 0), l -> {
                lines.add(l);
                if (lines.size() == 2) MacroPlayer.uiStop();
            }, ms -> { }, done::countDown);
            check(done.await(10, TimeUnit.SECONDS), "stopped");
            check(lines.size() > 2, "something was emitted after stop to lift pointers: " + lines);
            List<String> extra = lines.subList(2, lines.size());
            boolean ptrLift = extra.stream().anyMatch(s -> s.startsWith("ptr 1 ") || s.startsWith("ptr 3 "));
            boolean mptrLift = extra.stream().anyMatch(s -> s.startsWith("mptr 1 ") || s.startsWith("mptr 3 "));
            check(ptrLift, "ptr lifted: " + lines);
            check(mptrLift, "mptr lifted: " + lines);
            awaitIdle();
        }
        // (5) the bound key is consumed on down, repeat and up; other keys are not.
        {
            MacroPlayer.setBound(Arrays.asList(MacroPlayer.fromControlJson(macroControl(1, 1.0, 41))));
            check(MacroPlayer.gateBound(41, true), "bound key down consumed");
            check(MacroPlayer.gateBound(41, true), "bound key repeat consumed");
            check(MacroPlayer.gateBound(41, false), "bound key up consumed");
            check(!MacroPlayer.gateBound(42, true), "unbound key passes to the app");
            MacroPlayer.setBound(null);
            MacroPlayer.uiStop();
            for (int i = 0; i < 500 && MacroPlayer.isPlaying(); i++) Thread.sleep(10);
        }
        // (6) editor save keeps fields the editor does not model.
        {
            JSONObject tap = new JSONObject("{\"type\":\"tap\",\"x\":0.5,\"y\":0.5,\"key\":29,\"id\":\"t1\","
                + "\"pressMs\":120,\"walkKey\":30,\"walkScale\":1.5,\"smoothTicks\":4,\"zzUnknown\":\"keep-me\"}");
            JSONObject stick = new JSONObject("{\"type\":\"joystick\",\"cx\":0.2,\"cy\":0.7,\"radius\":0.1,"
                + "\"up\":51,\"down\":47,\"left\":29,\"right\":32,\"id\":\"j1\",\"pressMs\":90,\"walkKey\":31,"
                + "\"walkScale\":0.5,\"smoothTicks\":7,\"zzUnknown\":{\"a\":1}}");
            check(KeyBindProfiles.saveFromEditor(profile(tap, stick)), "editor save accepted");
            KeyBindProfiles.Profile p = KeyBindProfiles.load("MuiProf");
            check(p != null && p.controls.size() == 2, "two controls reload");
            for (int i = 0; i < 2; i++) {
                JSONObject want = i == 0 ? tap : stick, got = p.controls.get(i);
                for (String k : new String[] {"id", "pressMs", "walkKey", "walkScale", "smoothTicks", "zzUnknown"}) {
                    check(got.has(k) && got.get(k).toString().equals(want.get(k).toString()),
                        "control " + i + " keeps " + k + ": " + got);
                }
            }
        }
        // (7) an object with no controls/bindings is rejected; the stored file is untouched.
        {
            Path f = profileFile(home);
            byte[] before = Files.readAllBytes(f);
            int fired = saved.size();
            check(!KeyBindProfiles.saveFromEditor("{\"name\":\"MuiProf\",\"version\":2,\"zz\":1}"), "no controls key rejected");
            check(Arrays.equals(before, Files.readAllBytes(f)), "file byte-identical after rejected save");
            check(saved.size() == fired, "no reload event for a rejected save");
            File[] leftovers = f.getParent().toFile().listFiles((d, n) -> n.endsWith(".tmp"));
            check(leftovers == null || leftovers.length == 0, "no temp file left behind");
        }
        System.out.println("MacroUiIndependentTest OK (" + checks + " checks)");
        System.exit(0);
    }
}
