package java.lang.invoke;

/** Methods of <code>MethodHandles.Lookup</code>, whose object is null. See the README of these sources. */
final class MethodHandles$LookupMethods {
    static Class<?> ensureInitialized(MethodHandles.Lookup lookup, Class<?> type) {
        try {
            return Class.forName(type.getName(), true, type.getClassLoader());
        } catch (ClassNotFoundException e) {
            throw new NoClassDefFoundError(type.getName());
        }
    }
}
