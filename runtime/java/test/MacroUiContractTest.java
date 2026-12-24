package com.macapk.loader;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import org.json.JSONObject;

/** Contract tests for the P3-MACRO-UI carried items and the profile round trip.
 *  Plain main(); the clock is injected so nothing depends on wall time. */
public final class MacroUiContractTest {
    private static int checks;

    private static void check(boolean ok, String what) {
        checks++;
        if (!ok) { System.out.println("FAIL: " + what); System.exit(1); }
    }

    private static final String CONTROL = "{\"type\":\"macro\",\"name\":\"m\",\"key\":41,\"loops\":3,\"speed\":2.0,"
        + "\"events\":[[0,\"ptr 0 10 20\"],[100,\"ptr 2 11 21\"],[200,\"ptr 1 11 21\"]]}";

    public static void main(String[] a) throws Exception {
        // (1) profile control JSON -> Macro keeps loops, speed, key and every event.
        {
            MacroPlayer.Macro m = MacroPlayer.fromControlJson(new JSONObject(CONTROL));
            check(m != null && m.loops == 3 && m.speed == 2.0 && m.bindKey == 41 && m.events.size() == 3, "control parsed");
            check(m.events.get(1).atMs == 100 && m.events.get(1).line.equals("ptr 2 11 21"), "event kept");
            check(MacroPlayer.fromControlJson(new JSONObject("{\"type\":\"shake\",\"key\":1}")) == null, "other type ignored");
            check(MacroPlayer.fromControlJson(new JSONObject("{\"type\":\"macro\",\"key\":1,\"events\":[]}")) == null, "empty macro ignored");
            check(MacroPlayer.fromControlJson(new JSONObject("{\"type\":\"macro\",\"events\":[[0,\"evil 1\"]]}")) == null, "non host-input line dropped");
        }
        // (2) the profile macro plays loops times.
        {
            MacroPlayer.Macro m = MacroPlayer.fromControlJson(new JSONObject(CONTROL));
            List<String> lines = Collections.synchronizedList(new ArrayList<>());
            CountDownLatch done = new CountDownLatch(1);
            check(MacroPlayer.play(m, lines::add, ms -> { }, done::countDown), "play");
            check(done.await(10, TimeUnit.SECONDS), "done");
            check(lines.size() == 9, "3 loops x 3 events, got " + lines.size());
        }
        // (3) stop mid-gesture lifts the pointer that is still down.
        {
            MacroPlayer.Macro m = MacroPlayer.fromControlJson(new JSONObject(CONTROL));
            List<String> lines = Collections.synchronizedList(new ArrayList<>());
            CountDownLatch atMove = new CountDownLatch(1), done = new CountDownLatch(1);
            check(MacroPlayer.play(m, lines::add, ms -> {
                if (lines.size() == 2) { atMove.countDown(); MacroPlayer.stop(); Thread.sleep(5000); }
            }, done::countDown), "play");
            check(atMove.await(10, TimeUnit.SECONDS), "reached move");
            check(done.await(10, TimeUnit.SECONDS), "stopped");
            check(lines.equals(Arrays.asList("ptr 0 10 20", "ptr 2 11 21", "ptr 1 11 21")),
                "UP injected at last position after stop: " + lines);
            check(!MacroPlayer.isPlaying(), "idle after stop");
        }
        // (4) a gesture that already ended gets no extra lift.
        {
            MacroPlayer.Macro m = MacroPlayer.fromControlJson(new JSONObject(CONTROL));
            List<String> lines = Collections.synchronizedList(new ArrayList<>());
            CountDownLatch done = new CountDownLatch(1);
            MacroPlayer.play(m.with(1, 1.0, 41), lines::add, ms -> { }, done::countDown);
            check(done.await(10, TimeUnit.SECONDS), "done");
            check(lines.size() == 3, "no stray lift: " + lines);
        }
        // (5) multi-pointer left open is cancelled with the same pointer list.
        {
            List<MacroPlayer.Event> ev = Arrays.asList(
                new MacroPlayer.Event(0, "mptr 5 1 0:1:2:1:3:4"), new MacroPlayer.Event(50, "mptr 2 1 0:5:6:1:7:8"));
            MacroPlayer.Macro m = new MacroPlayer.Macro("mp", ev, 1, 1.0, 0);
            List<String> lines = Collections.synchronizedList(new ArrayList<>());
            CountDownLatch done = new CountDownLatch(1);
            MacroPlayer.play(m, lines::add, ms -> { }, done::countDown);
            check(done.await(10, TimeUnit.SECONDS), "done");
            check(lines.size() == 3 && lines.get(2).equals("mptr 3 1 0:5:6:1:7:8"), "mptr cancelled: " + lines);
        }
        // (6) bound-key gate: consumed, edge-only, other keys pass.
        {
            MacroPlayer.setBound(Arrays.asList(MacroPlayer.fromControlJson(new JSONObject(CONTROL))));
            check(MacroPlayer.gateBound(41, true), "bound key down consumed");
            check(MacroPlayer.gateBound(41, true), "auto-repeat consumed");
            check(MacroPlayer.gateBound(41, false), "bound key up consumed");
            check(!MacroPlayer.gateBound(42, true), "other key passes");
            check(!MacroPlayer.gateBound(0, true), "no-key passes");
            MacroPlayer.setBound(null);
            check(!MacroPlayer.gateBound(41, true), "unbound after profile change");
            MacroPlayer.stop();
            for (int i = 0; i < 200 && MacroPlayer.isPlaying(); i++) Thread.sleep(10);
        }
        System.out.println("MacroUiContractTest OK (" + checks + " checks)");
    }
}
