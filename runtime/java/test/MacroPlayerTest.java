package com.macapk.loader;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

/** Host test for MacroPlayer: loop count, 2x speed offsets, re-entry gate. */
public final class MacroPlayerTest {
    private static int failures;

    private static void check(boolean ok, String what) {
        if (!ok) { failures++; System.out.println("FAIL: " + what); }
        else System.out.println("ok: " + what);
    }

    private static MacroPlayer.Macro macro(int loops, double speed, int key) {
        return new MacroPlayer.Macro("t", Arrays.asList(
            new MacroPlayer.Event(0, "ptr 0 10 20"),
            new MacroPlayer.Event(100, "ptr 2 10 20"),
            new MacroPlayer.Event(300, "ptr 1 10 20")), loops, speed, key);
    }

    public static void main(String[] a) throws Exception {
        final List<String> lines = Collections.synchronizedList(new ArrayList<>());
        final List<Long> targets = Collections.synchronizedList(new ArrayList<>());
        final CountDownLatch done = new CountDownLatch(1);
        check(MacroPlayer.play(macro(3, 2.0, 0), lines::add, targets::add, done::countDown), "play starts");
        check(done.await(5, TimeUnit.SECONDS), "play finishes");
        check(lines.size() == 9, "3 loops x 3 events = 9 lines, got " + lines.size());
        check(targets.equals(Arrays.asList(0L, 50L, 150L, 150L, 200L, 300L, 300L, 350L, 450L)),
            "2x speed halves offsets; loops chain on scaled span: " + targets);
        check(!MacroPlayer.isPlaying(), "flag cleared after finish");

        final CountDownLatch gate = new CountDownLatch(1), first = new CountDownLatch(1);
        final List<String> got = Collections.synchronizedList(new ArrayList<>());
        final CountDownLatch done2 = new CountDownLatch(1);
        final MacroPlayer.Macro bound = macro(1, 1.0, 62);
        check(MacroPlayer.play(bound, l -> { got.add(l); first.countDown(); gate.await(); }, ms -> {}, done2::countDown),
            "bound macro starts");
        check(first.await(5, TimeUnit.SECONDS), "first event delivered");
        check(MacroPlayer.isPlaying(), "playing");
        check(MacroPlayer.keyGate(bound, 62, true, null), "bound key consumed during playback");
        check(!MacroPlayer.play(bound, got::add, ms -> {}, null), "re-entry refused");
        check(!MacroPlayer.keyGate(bound, 63, true, null), "unbound key not consumed");
        gate.countDown();
        check(done2.await(5, TimeUnit.SECONDS), "second play finishes");
        check(got.size() == 3, "bound key press during playback added no replay: " + got.size());

        final MacroPlayer.Macro rt = MacroPlayer.fromText(MacroPlayer.toText(macro(4, 1.5, 62)));
        check(rt != null && rt.loops == 4 && rt.speed == 1.5 && rt.bindKey == 62 && rt.events.size() == 3
            && rt.events.get(2).atMs == 300 && rt.events.get(2).line.equals("ptr 1 10 20"), "text round trip");
        check(MacroPlayer.fromText("bogus\n") == null, "bad header rejected");
        check(!MacroPlayer.startRecording(), "recording refused while recorder OFF");

        System.out.println(failures == 0 ? "PASS" : "FAILURES " + failures);
        System.exit(failures == 0 ? 0 : 1);
    }
}
