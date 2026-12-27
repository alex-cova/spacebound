package jdk.internal.vm;

import java.util.stream.Stream;


/**
 * Something that owns threads and hears when they start and end. The JDK's class also has them in a tree, for thread
 * dumps. See the README of these sources.
 */
public abstract class ThreadContainer {
    protected ThreadContainer(boolean shared) {}

    public String name() {
        return null;
    }

    public ThreadContainer parent() {
        return null;
    }

    public Stream<Thread> children() {
        return Stream.empty();
    }

    public ScopedValueContainer.BindingsSnapshot scopedValueBindings() {
        return null;
    }

    public long threadCount() {
        return threads().mapToLong(thread -> 1L).sum();
    }

    public abstract Stream<Thread> threads();

    public void onStart(Thread thread) {}

    public void onExit(Thread thread) {}

    @Override
    public String toString() {
        String name = name();
        return name != null && name.indexOf('@') >= 0
                ? name
                : (name == null ? getClass().getName() : name) + "@" + Integer.toHexString(System.identityHashCode(this));
    }
}
