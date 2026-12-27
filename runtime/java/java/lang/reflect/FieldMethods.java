package java.lang.reflect;

import java.lang.annotation.Annotation;
import java.util.Set;

/** Methods of <code>Field</code> that the runtime does not have. See the README of these sources. */
final class FieldMethods {
    static String toGenericString(Field field) {
        int modifiers = field.getModifiers();
        Type type = field.getGenericType();
        StringBuilder text = new StringBuilder();
        if (modifiers != 0) {
            text.append(Modifier.toString(modifiers)).append(' ');
        }
        return text.append(type.getTypeName()).append(' ')
                .append(field.getDeclaringClass().getTypeName()).append('.')
                .append(field.getName()).toString();
    }

    static Set<AccessFlag> accessFlags(Field field) {
        return AccessFlag.maskToAccessFlags(field.getModifiers(), AccessFlag.Location.FIELD);
    }

    static <T extends Annotation> T[] getAnnotationsByType(Field field, Class<T> type) {
        return ReflectionAnnotations.byType(field.getAnnotations(), type);
    }

    static <T extends Annotation> T[] getDeclaredAnnotationsByType(Field field, Class<T> type) {
        return ReflectionAnnotations.byType(field.getDeclaredAnnotations(), type);
    }
}
