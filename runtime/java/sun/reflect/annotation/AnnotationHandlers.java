package sun.reflect.annotation;

import java.lang.annotation.Annotation;
import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Method;
import java.util.LinkedHashMap;
import java.util.Map;

/** Makes the handler that the JDK has behind an annotation. In the runtime an annotation has none. */
public final class AnnotationHandlers {
    private AnnotationHandlers() {}

    public static InvocationHandler handler(Annotation annotation) {
        Class<? extends Annotation> type = annotation.annotationType();
        Map<String, Object> values = new LinkedHashMap<>();
        try {
            for (Method member : AnnotationType.getInstance(type).members().values()) {
                member.setAccessible(true);
                values.put(member.getName(), member.invoke(annotation));
            }
        } catch (ReflectiveOperationException e) {
            throw new IllegalArgumentException(e);
        }
        return new AnnotationInvocationHandler(type, values);
    }
}
