package java.lang.reflect;

/** A method of <code>Method</code> that the runtime does not have. See the README of these sources. */
final class MethodMethods {
    static String toGenericString(Method method) {
        return ExecutableMethods.toGenericString(method);
    }
}
