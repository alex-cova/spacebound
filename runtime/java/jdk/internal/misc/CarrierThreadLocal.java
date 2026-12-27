package jdk.internal.misc;

/** A value of the thread that carries virtual ones. Here every thread carries itself, so it is an ordinary value. */
public class CarrierThreadLocal<T> extends ThreadLocal<T> {
    public boolean isPresent() {
        return ThreadLocalMethods.isPresent(this);
    }

    @Override
    public T get() {
        return super.get();
    }

    @Override
    public void set(T value) {
        super.set(value);
    }

    @Override
    public void remove() {
        super.remove();
    }
}
