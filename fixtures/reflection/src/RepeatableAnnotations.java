// getAnnotationsByType on a repeated annotation reads the container annotation
// through its InvocationHandler (sun.reflect.annotation.AnnotationSupport).
import java.lang.annotation.*;
import java.lang.reflect.*;
import java.util.*;

public class RepeatableAnnotations {
    @Retention(RetentionPolicy.RUNTIME) @Repeatable(Tags.class) @interface Tag { String value(); }
    @Retention(RetentionPolicy.RUNTIME) @interface Tags { Tag[] value(); }

    @Tag("solo") static class One { }
    @Tag("one") @Tag("two") static class Two { }

    public static void main(String[] args) {
        System.out.println("single " + One.class.getAnnotationsByType(Tag.class).length);
        System.out.println("container " + Two.class.getAnnotation(Tags.class).value().length);
        Annotation a = One.class.getAnnotation(Tag.class);
        System.out.println("proxy " + Proxy.isProxyClass(a.getClass()));
        InvocationHandler handler = Proxy.getInvocationHandler(a);
        System.out.println("handler present " + (handler != null));
        try {
            System.out.println("handler value " + handler.invoke(a, Tag.class.getDeclaredMethod("value"), null));
        } catch (Throwable e) {
            System.out.println("handler threw " + e);
        }
        for (Tag t : Two.class.getAnnotationsByType(Tag.class)) System.out.println("repeated " + t.value());
        System.out.println("declared " + Two.class.getDeclaredAnnotationsByType(Tag.class).length);
    }
}
