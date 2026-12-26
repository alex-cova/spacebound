package jdk.internal.access;

/** A method that replaces the one of <code>SharedSecrets</code>. See the README of these sources. */
final class SharedSecretsMethods {
    static void ensureClassInitialized(Class<?> type) {
        try {
            Class.forName(type.getName(), true, null);
        } catch (ClassNotFoundException e) {
            throw new InternalError(e);
        }
    }
}
