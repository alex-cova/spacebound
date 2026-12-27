package java.lang.reflect;

/** A method of <code>Constructor</code> that the runtime does not have. See the README of these sources. */
final class ConstructorMethods {
    static String toGenericString(Constructor<?> constructor) {
        return ExecutableMethods.toGenericString(constructor);
    }

    static byte[] getTypeAnnotationBytes0(Constructor<?> constructor) {
        return null;
    }

    static AnnotatedType getAnnotatedReceiverType(Constructor<?> constructor) {
        return null;
    }
}
