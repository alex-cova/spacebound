package java.lang;

/** What other packages of the JDK ask of <code>ThreadLocal</code>. See the README of these sources. */
public final class ThreadLocalMethods {
    private ThreadLocalMethods() {}

    public static boolean isPresent(ThreadLocal<?> local) {
        return local.isCarrierThreadLocalPresent();
    }
}
