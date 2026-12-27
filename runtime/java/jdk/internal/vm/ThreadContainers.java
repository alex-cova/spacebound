package jdk.internal.vm;

/** The JDK's class lists all containers for thread dumps. See the README of these sources. */
public final class ThreadContainers {
    private ThreadContainers() {}

    public static boolean trackAllThreads() {
        return false;
    }

    public static ThreadContainer root() {
        return null;
    }

    public static ThreadContainer container(Thread thread) {
        return null;
    }

    public static Object registerContainer(ThreadContainer container) {
        return container;
    }

    public static void deregisterContainer(Object key) {}
}
