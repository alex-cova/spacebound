package sun.management;

/** A method of <code>VMManagementImpl</code>, whose fields native code sets. See the README of these sources. */
final class VMManagementImplMethods {
    /** {@link ThreadImplMethods} knows the owners of locks. */
    static boolean isSynchronizerUsageSupported(VMManagementImpl management) {
        return true;
    }
}
