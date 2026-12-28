package sun.reflect.annotation;

import java.lang.annotation.Annotation;
import java.lang.annotation.Inherited;
import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.util.HashMap;
import java.util.Map;

/** What reflection says about an annotation type. The JDK's class keeps itself in a field of <code>Class</code>. */
public class AnnotationType {
    private final Map<String, Class<?>> memberTypes = new HashMap<>();
    private final Map<String, Object> memberDefaults = new HashMap<>();
    private final Map<String, Method> members = new HashMap<>();
    private final RetentionPolicy retention;
    private final boolean inherited;

    public static AnnotationType getInstance(Class<? extends Annotation> type) {
        return new AnnotationType(type);
    }

    private AnnotationType(Class<? extends Annotation> type) {
        if (!type.isAnnotation()) {
            throw new IllegalArgumentException("Not an annotation type");
        }
        for (Method method : type.getDeclaredMethods()) {
            if (Modifier.isPublic(method.getModifiers()) && Modifier.isAbstract(method.getModifiers())
                    && !method.isSynthetic()) {
                String name = method.getName();
                memberTypes.put(name, invocationHandlerReturnType(method.getReturnType()));
                members.put(name, method);
                Object value = method.getDefaultValue();
                if (value != null) {
                    memberDefaults.put(name, value);
                }
            }
        }
        Retention kept = type.getDeclaredAnnotation(Retention.class);
        retention = kept == null ? RetentionPolicy.CLASS : kept.value();
        inherited = type.isAnnotationPresent(Inherited.class);
    }

    public static Class<?> invocationHandlerReturnType(Class<?> type) {
        return boxOf(type);
    }

    private static Class<?> boxOf(Class<?> type) {
        return type == byte.class ? Byte.class
                : type == char.class ? Character.class
                : type == double.class ? Double.class
                : type == float.class ? Float.class
                : type == int.class ? Integer.class
                : type == long.class ? Long.class
                : type == short.class ? Short.class
                : type == boolean.class ? Boolean.class
                : type;
    }

    public Map<String, Class<?>> memberTypes() {
        return memberTypes;
    }

    public Map<String, Method> members() {
        return members;
    }

    public Map<String, Object> memberDefaults() {
        return memberDefaults;
    }

    public RetentionPolicy retention() {
        return retention;
    }

    public boolean isInherited() {
        return inherited;
    }

    @Override
    public String toString() {
        return "Annotation Type:\n   Member types: " + memberTypes + "\n   Member defaults: " + memberDefaults
                + "\n   Retention policy: " + retention + "\n   Inherited: " + inherited;
    }
}
