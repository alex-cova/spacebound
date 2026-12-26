package sun.management;

import jdk.internal.access.SharedSecrets;

/** Methods that replace native ones of <code>ThreadImpl</code>. See the README of these sources. */
final class ThreadImplMethods {
    static Thread[] getThreads() {
        return SharedSecrets.getJavaLangAccess().getAllThreads();
    }
}
