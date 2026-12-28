package java.lang.reflect;

import java.lang.annotation.Annotation;

/** Calls of <code>AnnotatedElement</code>. The runtime has classes that implement it, but have no methods that an
 * interface could find. See the README of these sources. */
final class AnnotatedElementMethods {
    private static boolean isOfRuntime(AnnotatedElement element) {
        return element instanceof AccessibleObject || element instanceof Parameter || element instanceof RecordComponent;
    }

    static <T extends Annotation> T[] getAnnotationsByType(AnnotatedElement element, Class<T> type) {
        return element instanceof Class<?> found ? found.getAnnotationsByType(type)
                : isOfRuntime(element) ? AccessibleObjectMethods.annotationsByType(element, type)
                : element.getAnnotationsByType(type);
    }

    static <T extends Annotation> T[] getDeclaredAnnotationsByType(AnnotatedElement element, Class<T> type) {
        return element instanceof Class<?> found ? found.getDeclaredAnnotationsByType(type)
                : isOfRuntime(element) ? AccessibleObjectMethods.annotationsByType(element, type)
                : element.getDeclaredAnnotationsByType(type);
    }
}
