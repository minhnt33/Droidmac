package com.macapk.loader;

import java.util.function.BooleanSupplier;
import java.util.function.LongConsumer;

/**
 * Drives {@link VirtualTouchArbiter#tick} on a fixed period, but only while
 * something needs it: a held pointer, or a control whose repeats come from the
 * tick (turbo between taps holds no pointer). It stops itself once idle and
 * restarts on the next {@link #ensureRunning()}. Android-free: the scheduler
 * and the tick sink are injected.
 */
public final class ArbiterTickPump {
    public static final long PERIOD_MS = 16L;

    public interface Scheduler { void postDelayed(Runnable r, long delayMs); }

    private final Scheduler scheduler;
    private final BooleanSupplier needsTicks;
    private final LongConsumer tickSink;
    private final java.util.function.LongSupplier clock;
    private boolean running;

    public ArbiterTickPump(Scheduler scheduler, BooleanSupplier needsTicks,
                    LongConsumer tickSink, java.util.function.LongSupplier clock) {
        if (scheduler == null || needsTicks == null || tickSink == null || clock == null)
            throw new NullPointerException("pump collaborator");
        this.scheduler = scheduler;
        this.needsTicks = needsTicks;
        this.tickSink = tickSink;
        this.clock = clock;
    }

    public synchronized boolean isRunning() { return running; }

    /** Start the loop if it is not already running. Idempotent. */
    public void ensureRunning() {
        synchronized (this) {
            if (running) return;
            running = true;
        }
        scheduler.postDelayed(this::step, PERIOD_MS);
    }

    private void step() {
        try {
            tickSink.accept(clock.getAsLong());
        } catch (Throwable t) {
            // One bad tick must not crash the main looper; the loop keeps going.
            System.err.println("ArbiterTickPump: tick sink threw: " + t);
        } finally {
            boolean again;
            synchronized (this) {
                again = needsTicks.getAsBoolean();
                if (!again) running = false;
            }
            if (again) scheduler.postDelayed(this::step, PERIOD_MS);
        }
    }
}
