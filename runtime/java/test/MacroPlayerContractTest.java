package com.macapk.loader;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

/** Contract tests for MacroPlayer (P3-MACROS). Plain main(); no wall-clock dependence. */
public final class MacroPlayerContractTest {
    private static int checks;

    private static void check(boolean ok, String what) {
        checks++;
        if (!ok) { System.out.println("FAIL: " + what); System.exit(1); }
    }

    private static MacroPlayer.Macro macro(int loops, double speed, int key) {
        List<MacroPlayer.Event> ev = Arrays.asList(
            new MacroPlayer.Event(0, "ptr 1 2"),
            new MacroPlayer.Event(100, "keyev 4 down"),
            new MacroPlayer.Event(200, "mptr 3 4"));
        return new MacroPlayer.Macro("m1", ev, loops, speed, key);
    }

    private static void await(CountDownLatch l, String what) throws Exception {
        check(l.await(10, TimeUnit.SECONDS), "timeout: " + what);
    }

    public static void main(String[] a) throws Exception {
        // (1) loops=3 at speed 2: exactly 3x events, offsets halved, loops chained.
        {
            final List<String> lines = Collections.synchronizedList(new ArrayList<>());
            final List<Long> offs = Collections.synchronizedList(new ArrayList<>());
            final List<Thread> threads = Collections.synchronizedList(new ArrayList<>());
            final CountDownLatch done = new CountDownLatch(1);
            final Thread caller = Thread.currentThread();
            boolean started = MacroPlayer.play(macro(3, 2.0, 0),
                l -> { lines.add(l); threads.add(Thread.currentThread()); },
                ms -> offs.add(ms), done::countDown);
            check(started, "play returns true");
            await(done, "playback done");
            check(lines.size() == 9, "3 loops x 3 events dispatched, got " + lines.size());
            check(lines.subList(0, 3).equals(Arrays.asList("ptr 1 2", "keyev 4 down", "mptr 3 4")), "order");
            check(lines.subList(3, 6).equals(lines.subList(0, 3)) && lines.subList(6, 9).equals(lines.subList(0, 3)), "each loop repeats");
            check(offs.equals(Arrays.asList(0L, 50L, 100L, 100L, 150L, 200L, 200L, 250L, 300L)), "halved chained offsets: " + offs);
            for (Thread t : threads) check(t != caller, "dispatch off caller thread");
            check(!MacroPlayer.isPlaying(), "not playing after done");
        }
        // (2)+(3) bound key and second play() during playback.
        {
            final List<String> lines = Collections.synchronizedList(new ArrayList<>());
            final CountDownLatch inFirst = new CountDownLatch(1), release = new CountDownLatch(1), done = new CountDownLatch(1);
            final MacroPlayer.Macro m = macro(1, 1.0, 42);
            check(MacroPlayer.play(m, l -> {
                lines.add(l);
                inFirst.countDown();
                release.await();
            }, ms -> { }, done::countDown), "first play ok");
            await(inFirst, "first dispatch");
            check(MacroPlayer.isPlaying(), "playing");
            int before = lines.size();
            check(MacroPlayer.keyGate(m, 42, true, null), "bound key consumed during playback");
            check(MacroPlayer.keyGate(m, 42, false, null), "bound key up consumed");
            check(MacroPlayer.isPlaying(), "bound key did not stop");
            check(lines.size() == before, "bound key caused no extra dispatch");
            check(!MacroPlayer.keyGate(m, 7, true, null), "other key not consumed");
            check(!MacroPlayer.play(m, l -> lines.add("X"), ms -> { }, null), "second play rejected");
            release.countDown();
            await(done, "done");
            check(lines.size() == 3 && !lines.contains("X"), "exactly one run of 3 events: " + lines);
            check(!MacroPlayer.isPlaying(), "idle after done");
        }
        // (4) save/load round trip.
        {
            MacroPlayer.Macro m = macro(5, 1.5, 33);
            MacroPlayer.Macro r = MacroPlayer.fromText(MacroPlayer.toText(m));
            check(r != null, "parsed");
            check(r.name.equals(m.name), "name");
            check(r.loops == 5, "loops");
            check(Math.abs(r.speed - 1.5) < 1e-9, "speed");
            check(r.bindKey == 33, "key");
            check(r.events.size() == 3, "event count");
            for (int i = 0; i < 3; i++) {
                check(r.events.get(i).atMs == m.events.get(i).atMs && r.events.get(i).line.equals(m.events.get(i).line), "event " + i);
            }
            check(MacroPlayer.toText(m).startsWith("macro 1 name=m1 loops=5 "), "header format");
            check(MacroPlayer.toText(m).contains("\n+100 keyev 4 down\n"), "event line format");
            check(MacroPlayer.fromText("garbage 1\n+0 ptr 1") == null, "missing header -> null");
        }
        // (5) clamping.
        {
            check(macro(1, 1000.0, 0).speed == MacroPlayer.MAX_SPEED, "speed upper clamp");
            check(macro(1, 0.0001, 0).speed == MacroPlayer.MIN_SPEED, "speed lower clamp");
            check(macro(MacroPlayer.MAX_LOOPS + 500, 1.0, 0).loops == MacroPlayer.MAX_LOOPS, "loops upper clamp");
            check(MacroPlayer.scaled(200, 2.0) == 100, "scaled halves");
        }
        System.out.println("MacroPlayerContractTest OK (" + checks + " checks)");
    }
}
