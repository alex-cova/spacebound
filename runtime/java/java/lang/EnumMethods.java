package java.lang;

/** Methods of <code>Enum</code> that the runtime does not have. See the README of these sources. */
final class EnumMethods {
    static int hashCode(Enum<?> constant) {
        return System.identityHashCode(constant);
    }
}
