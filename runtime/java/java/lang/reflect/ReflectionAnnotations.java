package java.lang.reflect;

import java.lang.annotation.Annotation;
import java.lang.reflect.Array;
import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.List;

/** Repeats the JDK's AnnotatedElement.getAnnotationsByType over annotations the image kept. */
public final class ReflectionAnnotations {
    private ReflectionAnnotations() {}

    @SuppressWarnings("unchecked")
    public static <T extends Annotation> T[] byType(Annotation[] present, Class<T> type) {
        if (present == null || type == null) {
            throw new NullPointerException();
        }
        List<T> direct = new ArrayList<>();
        for (Annotation annotation : present) {
            if (type.isInstance(annotation)) {
                direct.add(type.cast(annotation));
            }
        }
        if (!direct.isEmpty()) {
            T[] result = (T[]) Array.newInstance(type, direct.size());
            for (int i = 0; i < result.length; i++) result[i] = direct.get(i);
            return result;
        }
        for (Annotation annotation : present) {
            try {
                Method value = annotation.annotationType().getDeclaredMethod("value");
                Class<?> returned = value.getReturnType();
                if (!returned.isArray() || returned.getComponentType() != type) continue;
                Object values = value.invoke(annotation);
                int count = Array.getLength(values);
                T[] result = (T[]) Array.newInstance(type, count);
                for (int i = 0; i < count; i++) result[i] = type.cast(Array.get(values, i));
                return result;
            } catch (Throwable ignored) {
                // Not a container of this type.
            }
        }
        return (T[]) Array.newInstance(type, 0);
    }
}
