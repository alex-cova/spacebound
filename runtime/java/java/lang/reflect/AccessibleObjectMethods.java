package java.lang.reflect;

import java.lang.annotation.Annotation;
import java.util.Objects;

/** Methods of <code>AccessibleObject</code> that the runtime does not have. See the README of these sources. */
final class AccessibleObjectMethods {
    static void setAccessible(AccessibleObject[] array, boolean flag) {
        for (AccessibleObject object : Objects.requireNonNull(array)) {
            object.setAccessible(flag);
        }
    }

    static <T extends Annotation> T[] getAnnotationsByType(AccessibleObject element, Class<T> type) {
        return ReflectionAnnotations.byType(element.getAnnotations(), type);
    }

    static <T extends Annotation> T[] getDeclaredAnnotationsByType(AccessibleObject element, Class<T> type) {
        return ReflectionAnnotations.byType(element.getDeclaredAnnotations(), type);
    }
}
