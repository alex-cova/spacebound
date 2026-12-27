package jdk.internal.misc;

import java.util.concurrent.atomic.AtomicInteger;

/**
 * A thread for the JDK's own work. The JDK's class sets fields of <code>Thread</code>, which the runtime does not
 * have as fields. See the README of these sources.
 */
public final class InnocuousThread extends Thread {
    private static final AtomicInteger NUMBER = new AtomicInteger(1);

    private boolean isMade;

    private InnocuousThread(Runnable target, String name, ClassLoader loader) {
        super(null, target, name, 0, false);
        super.setContextClassLoader(loader);
        isMade = true;
    }

    public static Thread newThread(Runnable target) {
        return newThread(newName(), target);
    }

    public static Thread newThread(String name, Runnable target) {
        return newThread(name, target, -1);
    }

    public static Thread newThread(String name, Runnable target, int priority) {
        return createThread(name, target, ClassLoader.getSystemClassLoader(), priority);
    }

    public static Thread newSystemThread(Runnable target) {
        return newSystemThread(newName(), target);
    }

    public static Thread newSystemThread(String name, Runnable target) {
        return newSystemThread(name, target, -1);
    }

    public static Thread newSystemThread(String name, Runnable target, int priority) {
        return newSystemThread(name, target, 0, priority);
    }

    public static Thread newSystemThread(String name, Runnable target, long stackSize, int priority) {
        return createThread(name, target, null, priority);
    }

    private static Thread createThread(String name, Runnable target, ClassLoader loader, int priority) {
        Thread thread = new InnocuousThread(target, name, loader);
        if (priority >= 0) {
            thread.setPriority(priority);
        }
        return thread;
    }

    public native void eraseThreadLocals();

    private static String newName() {
        return "InnocuousThread-" + NUMBER.getAndIncrement();
    }

    @Override
    public void run() {
        super.run();
    }

    @Override
    public void setUncaughtExceptionHandler(UncaughtExceptionHandler handler) {
        // The thread ignores it.
    }

    @Override
    public void setContextClassLoader(ClassLoader loader) {
        if (isMade && loader != ClassLoader.getSystemClassLoader()) {
            throw new SecurityException("setContextClassLoader");
        }
    }
}
