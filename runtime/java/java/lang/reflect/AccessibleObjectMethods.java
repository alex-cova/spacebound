package java.lang.reflect;

import java.lang.annotation.Annotation;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Objects;
import sun.reflect.annotation.AnnotationSupport;

/** Methods of <code>AccessibleObject</code> that the runtime does not have. See the README of these sources. */
public final class AccessibleObjectMethods {
    static void setAccessible(AccessibleObject[] objects, boolean flag) {
        for (AccessibleObject object : objects) {
            object.setAccessible(flag);
        }
    }

    static <T extends Annotation> T[] getAnnotationsByType(AccessibleObject object, Class<T> type) {
        return annotationsByType(object, type);
    }

    static <T extends Annotation> T[] getDeclaredAnnotationsByType(AccessibleObject object, Class<T> type) {
        return annotationsByType(object, type);
    }

    static <T extends Annotation> T[] annotationsByType(AnnotatedElement element, Class<T> type) {
        Objects.requireNonNull(type);
        return AnnotationSupport.getDirectlyAndIndirectlyPresent(declaredAnnotations(element), type);
    }

    public static Map<Class<? extends Annotation>, Annotation> declaredAnnotations(AnnotatedElement element) {
        Map<Class<? extends Annotation>, Annotation> declared = new LinkedHashMap<>();
        for (Annotation annotation : element.getDeclaredAnnotations()) {
            declared.put(annotation.annotationType(), annotation);
        }
        return declared;
    }
}
