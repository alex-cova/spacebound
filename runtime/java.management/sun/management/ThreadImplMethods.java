package sun.management;

import jdk.internal.access.SharedSecrets;

/** Methods that replace native ones of <code>ThreadImpl</code>. See the README of these sources. */
final class ThreadImplMethods {
    static Thread[] getThreads() {
        return SharedSecrets.getJavaLangAccess().getAllThreads();
    }

    /** No thread waits on a monitor of the runtime that the JVM reports as a deadlock here. */
    static long[] findDeadlockedThreads(ThreadImpl ignored) {
        return new long[0];
    }

    static long[] findMonitorDeadlockedThreads(ThreadImpl ignored) {
        return new long[0];
    }
}
