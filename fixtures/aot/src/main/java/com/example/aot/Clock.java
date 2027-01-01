package com.example.aot;

/** A class of the program that only a factory method makes. */
public final class Clock {
    private final String zone;
    private int ticks;

    Clock(String zone) {
        this.zone = zone;
    }

    public synchronized String tick() {
        return zone + "#" + ++ticks;
    }
}
