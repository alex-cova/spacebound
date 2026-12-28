package jdk.internal.reflect;

import java.lang.reflect.Method;

/**
 * What the JDK's reflection of annotations asks for. The JDK's own class writes class files at run time. See the README
 * of these sources.
 */
public class ReflectionFactory {
    private static final ReflectionFactory INSTANCE = new ReflectionFactory();

    private ReflectionFactory() {}

    public static ReflectionFactory getReflectionFactory() {
        return INSTANCE;
    }

    /** Another object for the method, so that making it accessible changes only that one. */
    public Method leafCopyMethod(Method method) {
        for (Method each : method.getDeclaringClass().getDeclaredMethods()) {
            if (each.equals(method)) {
                return each;
            }
        }
        throw new InternalError(method.toString());
    }
}
