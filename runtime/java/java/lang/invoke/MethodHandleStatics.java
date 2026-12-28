package java.lang.invoke;

/** The errors that the JDK's {@code MethodType} throws. The rest of the original belongs to the JVM. */
class MethodHandleStatics {
    static final jdk.internal.misc.Unsafe UNSAFE = jdk.internal.misc.Unsafe.getUnsafe();

    private MethodHandleStatics() {}

    static InternalError newInternalError(String message) {
        return new InternalError(message);
    }

    static InternalError newInternalError(String message, Exception cause) {
        return new InternalError(message, cause);
    }

    static InternalError newInternalError(Exception cause) {
        return new InternalError(cause);
    }

    static RuntimeException newIllegalStateException(String message) {
        return new IllegalStateException(message);
    }

    static RuntimeException newIllegalStateException(String message, Object obj) {
        return new IllegalStateException(message(message, obj));
    }

    static RuntimeException newIllegalArgumentException(String message) {
        return new IllegalArgumentException(message);
    }

    static RuntimeException newIllegalArgumentException(String message, Object obj) {
        return new IllegalArgumentException(message(message, obj));
    }

    static RuntimeException newIllegalArgumentException(String message, Object obj, Object obj2) {
        return new IllegalArgumentException(message(message, obj, obj2));
    }

    private static String message(String message, Object obj) {
        return obj == null ? message : message + ": " + obj;
    }

    private static String message(String message, Object obj, Object obj2) {
        return obj == null && obj2 == null ? message : message + ": " + obj + ", " + obj2;
    }
}
