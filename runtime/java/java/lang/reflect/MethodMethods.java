package java.lang.reflect;

import java.lang.annotation.Annotation;
import java.util.Set;

/** A method of <code>Method</code> that the runtime does not have. See the README of these sources. */
public final class MethodMethods {
    /** Calls the method itself, also where the class of the object overrides it. The caller has checked that it may. */
    public static Object invokeExactly(Method method, Object object, Object[] args) throws InvocationTargetException {
        if (method.getDeclaringClass() == object.getClass() || Modifier.isPrivate(method.getModifiers())) {
            try {
                return method.invoke(object, args);
            } catch (IllegalAccessException e) {
                throw new IllegalAccessError(e.getMessage());
            }
        }
        return callExactly(method, object, args);
    }

    private static native Object callExactly(Method method, Object object, Object[] args) throws InvocationTargetException;

    static String toGenericString(Method method) {
        return ExecutableMethods.toGenericString(method);
    }

    static Set<AccessFlag> accessFlags(Method method) {
        return ExecutableMethods.accessFlags(method);
    }

    static AnnotatedType getAnnotatedReturnType(Method method) {
        return ExecutableMethods.getAnnotatedReturnType(method);
    }

    static AnnotatedType getAnnotatedReceiverType(Method method) {
        return ExecutableMethods.getAnnotatedReceiverType(method);
    }

    static AnnotatedType[] getAnnotatedParameterTypes(Method method) {
        return ExecutableMethods.getAnnotatedParameterTypes(method);
    }

    static AnnotatedType[] getAnnotatedExceptionTypes(Method method) {
        return ExecutableMethods.getAnnotatedExceptionTypes(method);
    }

    static <T extends Annotation> T[] getAnnotationsByType(Method method, Class<T> type) {
        return AccessibleObjectMethods.annotationsByType(method, type);
    }

    static <T extends Annotation> T[] getDeclaredAnnotationsByType(Method method, Class<T> type) {
        return AccessibleObjectMethods.annotationsByType(method, type);
    }
}
