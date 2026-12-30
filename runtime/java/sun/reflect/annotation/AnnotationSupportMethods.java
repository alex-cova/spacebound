package sun.reflect.annotation;

import java.lang.annotation.Annotation;
import java.lang.annotation.AnnotationFormatError;
import java.lang.reflect.Method;

/**
 * Replaces a method of AnnotationSupport that asks a container annotation for
 * its InvocationHandler. The annotations of the runtime have none.
 */
final class AnnotationSupportMethods {
    static Annotation[] getValueArray(Annotation container) {
        try {
            Method value = container.annotationType().getDeclaredMethod("value");
            value.setAccessible(true);
            return (Annotation[]) value.invoke(container);
        } catch (ReflectiveOperationException | ClassCastException e) {
            throw new AnnotationFormatError(container + " is an invalid container for repeating annotations", e);
        }
    }
}
