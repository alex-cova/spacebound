package java.lang.reflect;

import java.lang.annotation.Annotation;
import java.util.Set;
import sun.reflect.annotation.TypeAnnotation.TypeAnnotationTarget;
import sun.reflect.annotation.TypeAnnotationParser;

/** Methods of <code>Field</code> that the runtime does not have. See the README of these sources. */
final class FieldMethods {
    static String toGenericString(Field field) {
        int modifiers = field.getModifiers();
        return (modifiers == 0 ? "" : Modifier.toString(modifiers) + " ") + field.getGenericType().getTypeName() + " "
                + field.getDeclaringClass().getTypeName() + "." + field.getName();
    }

    static Set<AccessFlag> accessFlags(Field field) {
        return AccessFlag.maskToAccessFlags(field.getModifiers(), AccessFlag.Location.FIELD);
    }

    static AnnotatedType getAnnotatedType(Field field) {
        return TypeAnnotationParser.buildAnnotatedType(
                null, null, field, field.getDeclaringClass(), field.getGenericType(), TypeAnnotationTarget.FIELD);
    }

    static <T extends Annotation> T[] getAnnotationsByType(Field field, Class<T> type) {
        return AccessibleObjectMethods.annotationsByType(field, type);
    }

    static <T extends Annotation> T[] getDeclaredAnnotationsByType(Field field, Class<T> type) {
        return AccessibleObjectMethods.annotationsByType(field, type);
    }
}
