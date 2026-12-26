package jdk.internal.vm;

/** The JDK's class lists all containers for thread dumps. See the README of these sources. */
public final class ThreadContainers {
    private ThreadContainers() {}

    public static Object registerContainer(ThreadContainer container) {
        return container;
    }

    public static void deregisterContainer(Object key) {}
}
