package jdk.internal.misc;

/** A value of the thread that carries virtual ones. Here every thread carries itself, so it is an ordinary value. */
public class CarrierThreadLocal<T> extends ThreadLocal<T> {
    public boolean isPresent() {
        return ThreadLocalMethods.isPresent(this);
    }
}
