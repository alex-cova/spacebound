package java.lang.reflect;

import java.lang.annotation.Annotation;
import sun.reflect.annotation.TypeAnnotation.TypeAnnotationTarget;
import sun.reflect.annotation.TypeAnnotationParser;

/** Methods of <code>RecordComponent</code> that the runtime does not have. See the README of these sources. */
final class RecordComponentMethods {
    static String getGenericSignature(RecordComponent component) {
        return signature(component);
    }

    private static native String signature(RecordComponent component);

    static AnnotatedType getAnnotatedType(RecordComponent component) {
        return TypeAnnotationParser.buildAnnotatedType(
                null, null, component, component.getDeclaringRecord(), component.getGenericType(), TypeAnnotationTarget.FIELD);
    }

    static <T extends Annotation> T[] getAnnotationsByType(RecordComponent component, Class<T> type) {
        return AccessibleObjectMethods.annotationsByType(component, type);
    }

    static <T extends Annotation> T[] getDeclaredAnnotationsByType(RecordComponent component, Class<T> type) {
        return AccessibleObjectMethods.annotationsByType(component, type);
    }
}
