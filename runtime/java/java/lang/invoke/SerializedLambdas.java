package java.lang.invoke;

/** The method <code>writeReplace</code> that the JVM gives the class of a serializable lambda. */
final class SerializedLambdas {
    private SerializedLambdas() {}

    static Object describe(Object lambda) throws ClassNotFoundException {
        Class<?> type = lambda.getClass();
        String[] parts = form(type).split("\n");
        Class<?> capturing = Class.forName(parts[0].replace('/', '.'), false, type.getClassLoader());
        for (int i = 1; i < 9; i++) {
            // Constants in the JVM's class. A stream has equal ones once.
            parts[i] = parts[i].intern();
        }
        return new SerializedLambda(
                capturing, parts[1], parts[2], parts[3], Integer.parseInt(parts[4]), parts[5], parts[6], parts[7],
                parts[8], captured(lambda));
    }

    /** What the compiler knows of the lambda, a line for each part. */
    private static native String form(Class<?> type);

    private static native Object[] captured(Object lambda);
}
