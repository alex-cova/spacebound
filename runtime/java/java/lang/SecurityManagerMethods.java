package java.lang;

/** Methods that replace ones of <code>SecurityManager</code>. See the README of these sources. */
final class SecurityManagerMethods {
    /** The runtime knows the modules of the JDK; no package of them is non-exported here. */
    static void addNonExportedPackages(ModuleLayer layer) {
    }

    /** The classes of the calls under way, from the one that asks. */
    static Class<?>[] getClassContext(SecurityManager manager) {
        return StackWalker.getInstance(StackWalker.Option.RETAIN_CLASS_REFERENCE)
                .walk(frames -> frames.skip(1).map(StackWalker.StackFrame::getDeclaringClass).toArray(Class<?>[]::new));
    }
}
