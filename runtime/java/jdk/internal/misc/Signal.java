package jdk.internal.misc;

import java.util.HashMap;
import java.util.Map;
import java.util.Objects;

/** Signals of the system. A thread that starts with the first handler runs them. See the README of these sources. */
public final class Signal {
    public interface Handler {
        /** What the system does without a program that cares. */
        Handler SIG_DFL = new NativeHandler(0);

        Handler SIG_IGN = new NativeHandler(1);

        void handle(Signal signal);
    }

    static final class NativeHandler implements Handler {
        private final long handler;

        NativeHandler(long handler) {
            this.handler = handler;
        }

        @Override
        public void handle(Signal signal) {
            throw new UnsupportedOperationException("invoking native signal handle not supported");
        }

        @Override
        public String toString() {
            if (this == Handler.SIG_DFL) return "SIG_DFL";
            if (this == Handler.SIG_IGN) return "SIG_IGN";
            return super.toString();
        }
    }

    private static final class Dispatcher implements Runnable {
        static {
            open();
            Thread thread = InnocuousThread.newSystemThread("Signal Dispatcher", new Dispatcher());
            thread.setDaemon(true);
            thread.start();
        }

        static void start() {}

        @Override
        public void run() {
            while (true) {
                dispatch(await());
            }
        }
    }

    private static final Map<Signal, Handler> HANDLERS = new HashMap<>();
    private static final Map<Integer, Signal> SIGNALS = new HashMap<>();

    private final int number;
    private final String name;

    public Signal(String name) {
        Objects.requireNonNull(name, "sigName");
        if (name.startsWith("SIG")) {
            throw new IllegalArgumentException("Unknown signal: " + name.substring(3));
        }
        this.name = name;
        number = number(name);
        if (number < 0) {
            throw new IllegalArgumentException("Unknown signal: " + name);
        }
    }

    public int getNumber() {
        return number;
    }

    public String getName() {
        return name;
    }

    @Override
    public boolean equals(Object other) {
        return other instanceof Signal signal && signal.number == number && signal.name.equals(name);
    }

    @Override
    public int hashCode() {
        return number;
    }

    @Override
    public String toString() {
        return "SIG" + name;
    }

    public static synchronized Handler handle(Signal signal, Handler handler) {
        Objects.requireNonNull(signal, "sig");
        Objects.requireNonNull(handler, "handler");
        long kind = handler instanceof NativeHandler system ? system.handler : 2;
        if (kind == 2) {
            Dispatcher.start();
        }
        long before = install(signal.number, kind);
        if (before < 0) {
            throw new IllegalArgumentException("Signal already used by VM or OS: " + signal);
        }
        SIGNALS.put(signal.number, signal);
        Handler old = HANDLERS.remove(signal);
        if (kind == 2) {
            HANDLERS.put(signal, handler);
        }
        return before == 0 ? Handler.SIG_DFL : before == 1 ? Handler.SIG_IGN : before == 2 ? old : new NativeHandler(before);
    }

    public static void raise(Signal signal) {
        Objects.requireNonNull(signal, "sig");
        boolean isHandled;
        synchronized (Signal.class) {
            isHandled = HANDLERS.containsKey(signal);
        }
        if (!isHandled) {
            throw new IllegalArgumentException("Unhandled signal: " + signal);
        }
        send(signal.number);
    }

    /** Runs a handler in a thread of its own, since it can take long. */
    private static void dispatch(int number) {
        Signal signal;
        Handler handler;
        synchronized (Signal.class) {
            signal = SIGNALS.get(number);
            handler = HANDLERS.get(signal);
        }
        if (handler != null) {
            Thread thread = new Thread(null, () -> handler.handle(signal), signal + " handler", 0, false);
            thread.setDaemon(false);
            thread.start();
        }
    }

    private static native int number(String name);

    private static native long install(int number, long handler);

    private static native void send(int number);

    private static native void open();

    /** Waits for a signal and returns its number. */
    private static native int await();
}
