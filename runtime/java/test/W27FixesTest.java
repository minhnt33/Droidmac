package com.macapk.loader;

import java.io.File;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import org.json.JSONObject;

/** Wave 27 fixes: held-key reset, keyev lift on stop, stop-key trim, atomic save
 *  cleanup, play refused while recording. Plain main(); injected clock. */
public final class W27FixesTest {
    private static int checks;

    private static void check(boolean ok, String what) {
        checks++;
        if (!ok) { System.out.println("FAIL: " + what); System.exit(1); }
    }

    private static final String CONTROL = "{\"type\":\"macro\",\"name\":\"m\",\"key\":41,\"loops\":1,\"speed\":1.0,"
        + "\"events\":[[0,\"ptr 0 10 20\"],[100,\"ptr 1 10 20\"]]}";

    private static MacroPlayer.Macro bound() throws Exception {
        return MacroPlayer.fromControlJson(new JSONObject(CONTROL));
    }

    private static void settle() throws InterruptedException {
        for (int i = 0; i < 300 && MacroPlayer.isPlaying(); i++) Thread.sleep(10);
    }

    public static void main(String[] a) throws Exception {
        File home = java.nio.file.Files.createTempDirectory("w27home").toFile();
        System.setProperty("user.home", home.getAbsolutePath());

        // (1) setBound clears the held set: a press after a swap is an edge again.
        {
            MacroPlayer.setBound(Arrays.asList(bound()));
            MacroPlayer.gateBound(41, true);
            MacroPlayer.stop(); settle();
            MacroPlayer.setBound(Arrays.asList(bound()));
            MacroPlayer.gateBound(41, true);
            check(MacroPlayer.isPlaying(), "press after setBound is an edge");
            MacroPlayer.stop(); settle();
            MacroPlayer.setBound(null);
        }
        // (1b) behaviourally: without a reset a repeated down is not an edge, with one it is.
        {
            MacroPlayer.setBound(Arrays.asList(bound()));
            MacroPlayer.gateBound(41, true);
            MacroPlayer.stop(); settle();
            MacroPlayer.gateBound(41, true);          // still "held": no edge
            check(!MacroPlayer.isPlaying(), "no restart without key-up");
            MacroPlayer.resetHeld();
            MacroPlayer.gateBound(41, true);          // edge again
            check(MacroPlayer.isPlaying(), "edge after resetHeld starts playback");
            MacroPlayer.stop(); settle();
            MacroPlayer.setBound(null);
        }
        // (2) keyev DOWN left open is lifted on stop; a closed pair gets no extra UP.
        {
            List<MacroPlayer.Event> ev = Arrays.asList(
                new MacroPlayer.Event(0, "keyev 0 59 0 1"), new MacroPlayer.Event(50, "keyev 0 29 97 1"),
                new MacroPlayer.Event(100, "keyev 1 29 97 1"), new MacroPlayer.Event(150, "ptr 0 1 2"));
            MacroPlayer.Macro m = new MacroPlayer.Macro("k", ev, 1, 1.0, 0);
            List<String> lines = Collections.synchronizedList(new ArrayList<>());
            CountDownLatch done = new CountDownLatch(1);
            check(MacroPlayer.play(m, lines::add, ms -> {
                if (lines.size() == 4) { MacroPlayer.stop(); Thread.sleep(5000); }
            }, done::countDown), "play");
            check(done.await(10, TimeUnit.SECONDS), "stopped");
            check(lines.size() == 6 && lines.get(4).equals("keyev 1 59 0 1") && lines.get(5).equals("ptr 1 1 2"),
                "open shift and finger lifted: " + lines);
            check(!lines.contains("keyev 1 29 97 1") || lines.indexOf("keyev 1 29 97 1") == 2, "closed key not re-lifted");
        }
        // (3) trailing Shift / F1 keyevs are trimmed from a recording; earlier ones stay.
        {
            check(MacroPlayer.stopRecording("x") == null, "not recording");
            MacroPlayer.sCapture = new ArrayList<>();
            MacroPlayer.capture(0, "ptr 0 1 2");
            MacroPlayer.capture(10, "ptr 1 1 2");
            MacroPlayer.capture(20, "keyev 0 59 0 1");
            MacroPlayer.capture(30, "keyev 0 131 0 1");
            MacroPlayer.capture(40, "keyev 1 131 0 1");
            MacroPlayer.Macro m = MacroPlayer.stopRecording("x");
            check(m != null && m.events.size() == 2 && m.events.get(1).line.equals("ptr 1 1 2"), "stop keys trimmed");
            MacroPlayer.sCapture = new ArrayList<>();
            MacroPlayer.capture(0, "keyev 0 59 0 1");
            MacroPlayer.capture(10, "keyev 0 29 97 1");
            MacroPlayer.capture(20, "keyev 1 29 97 1");
            MacroPlayer.capture(30, "keyev 0 59 0 1");
            m = MacroPlayer.stopRecording("x");
            check(m != null && m.events.size() == 3, "earlier modifier events kept: " + (m == null ? "null" : m.events.size()));
            MacroPlayer.sCapture = new ArrayList<>();
            MacroPlayer.capture(0, "keyev 0 59 0 1");
            check(MacroPlayer.stopRecording("x") == null, "only stop keys gives no macro");
        }
        // (4) the save leaves no tmp, and a failing move cleans its tmp.
        {
            List<KeyBindProfiles.Binding> bs = new ArrayList<>();
            check(KeyBindProfiles.save(new KeyBindProfiles.Profile("Ok", null, bs)), "save ok");
            File dir = new File(home, "Library/Application Support/Droidmac/keybinds");
            check(dir.list((d, n) -> n.endsWith(".tmp")).length == 0, "no tmp after a good save");
            File blocker = new File(dir, "Blocked.json");
            check(blocker.mkdirs() && new File(blocker, "keep").createNewFile(), "block dest with a non-empty dir");
            check(!KeyBindProfiles.save(new KeyBindProfiles.Profile("Blocked", null, bs)), "failing save returns false");
            check(dir.list((d, n) -> n.endsWith(".tmp")).length == 0, "tmp deleted after a failed move");
        }
        // (5) play refused while recording (play, uiPlay and the bound key).
        {
            MacroPlayer.sCapture = new ArrayList<>();
            check(!MacroPlayer.play(bound(), line -> { }, ms -> { }, null), "play refused while recording");
            check(!MacroPlayer.uiPlay(CONTROL), "uiPlay refused while recording");
            MacroPlayer.setBound(Arrays.asList(bound()));
            MacroPlayer.gateBound(41, true);
            check(!MacroPlayer.isPlaying(), "bound key refused while recording");
            MacroPlayer.setBound(null);
            MacroPlayer.stopRecording("x");
            CountDownLatch done = new CountDownLatch(1);
            check(MacroPlayer.play(bound(), line -> { }, ms -> { }, done::countDown), "play allowed after recording");
            check(done.await(10, TimeUnit.SECONDS), "done");
        }
        System.out.println("W27FixesTest OK (" + checks + " checks)");
    }
}
