package sun.management;

/** Methods of <code>VMManagementImpl</code>, whose fields native code sets. See the README of these sources. */
final class VMManagementImplMethods {
    static boolean isCurrentThreadCpuTimeSupported(VMManagementImpl management) {
        return true;
    }

    static boolean isOtherThreadCpuTimeSupported(VMManagementImpl management) {
        return true;
    }

    /** {@link ThreadImplMethods} knows what a thread has locked. */
    static boolean isObjectMonitorUsageSupported(VMManagementImpl management) {
        return true;
    }

    /** {@link ThreadImplMethods} knows the owners of locks that a thread waits for. */
    static boolean isSynchronizerUsageSupported(VMManagementImpl management) {
        return true;
    }
}
