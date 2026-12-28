package java.lang.reflect;

import java.lang.annotation.Annotation;
import java.util.Set;

/** A method of <code>Constructor</code> that the runtime does not have. See the README of these sources. */
final class ConstructorMethods {
    static String toGenericString(Constructor<?> constructor) {
        return ExecutableMethods.toGenericString(constructor);
    }

    static byte[] getTypeAnnotationBytes0(Constructor<?> constructor) {
        return null;
    }

    static Set<AccessFlag> accessFlags(Constructor<?> constructor) {
        return ExecutableMethods.accessFlags(constructor);
    }

    static AnnotatedType getAnnotatedReturnType(Constructor<?> constructor) {
        return ExecutableMethods.getAnnotatedReturnType(constructor);
    }

    static AnnotatedType getAnnotatedReceiverType(Constructor<?> constructor) {
        return ExecutableMethods.getAnnotatedReceiverType(constructor);
    }

    static AnnotatedType[] getAnnotatedParameterTypes(Constructor<?> constructor) {
        return ExecutableMethods.getAnnotatedParameterTypes(constructor);
    }

    static AnnotatedType[] getAnnotatedExceptionTypes(Constructor<?> constructor) {
        return ExecutableMethods.getAnnotatedExceptionTypes(constructor);
    }

    static <T extends Annotation> T[] getAnnotationsByType(Constructor<?> constructor, Class<T> type) {
        return AccessibleObjectMethods.annotationsByType(constructor, type);
    }

    static <T extends Annotation> T[] getDeclaredAnnotationsByType(Constructor<?> constructor, Class<T> type) {
        return AccessibleObjectMethods.annotationsByType(constructor, type);
    }
}
