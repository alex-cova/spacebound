package jdk.internal.vm;

/**
 * What <code>ScopedValue</code> runs its operations in, from JDK 25 on. The
 * JDK's class also checks the scopes of structured concurrency, which is a
 * preview feature; here an operation just runs. See the README of these sources.
 */
public class ScopedValueContainer {
    public static void run(Runnable operation) {
        operation.run();
    }

    public static <V, X extends Throwable> V call(ScopedValue.CallableOp<V, X> operation) throws X {
        return operation.call();
    }
}
