package jdk.internal.vm;

/**
 * Continuation capability of the runtime. Virtual threads here run on a thread of the system, as on a JVM without
 * continuations. See the README of these sources.
 */
public class ContinuationSupport {
    private ContinuationSupport() {}

    public static boolean isSupported() {
        return false;
    }

    public static void ensureSupported() {
        throw new UnsupportedOperationException("VM does not support continuations");
    }

    public static void pinIfSupported() {}

    public static void unpinIfSupported() {}
}
