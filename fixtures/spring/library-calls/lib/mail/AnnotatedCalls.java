package mail;

import java.lang.annotation.Annotation;
import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.util.Arrays;
import java.util.Comparator;

/** Methods that only reflection calls: members of annotations and proxies, and methods that have an annotation. */
public class AnnotatedCalls {
    @Retention(RetentionPolicy.RUNTIME)
    @interface Field {
        String name() default "";
        int[] sizes() default {1, 2};
        Class<?> type() default String.class;
    }

    /** Stands in for the annotation, as JAXB's classes do. */
    static class Stand implements Field {
        @Override public String name() { return "stand"; }
        @Override public int[] sizes() { return new int[] {7}; }
        @Override public Class<?> type() { return Long.class; }
        @Override public Class<? extends Annotation> annotationType() { return Field.class; }
    }

    interface Shape {
        @Field(name = "area") default double area(double scale) { return 2 * scale; }
        long corners(int extra);
        int broken();
        String wrong();
    }

    @Field(name = "square", type = Integer.class)
    static class Square implements Shape {
        @Override public long corners(int extra) { return 4 + extra; }
        @Override public int broken() { return 0; }
        @Override public String wrong() { return ""; }
        @Field(name = "side") int side() { return 3; }
        @Field String fails() { throw new IllegalStateException("fails"); }
    }

    static void members(Annotation annotation) throws Exception {
        Method[] methods = annotation.annotationType().getDeclaredMethods();
        Arrays.sort(methods, Comparator.comparing(Method::getName));
        for (Method method : methods) {
            Object value = method.invoke(annotation);
            System.out.println(method.getName() + " " + (value instanceof int[] sizes ? Arrays.toString(sizes) : value));
        }
    }

    static void call(Object target, Method method, Object... arguments) {
        try {
            System.out.println(method.getName() + " = " + method.invoke(target, arguments));
        } catch (InvocationTargetException e) {
            System.out.println(method.getName() + " threw " + e.getCause().getClass().getName());
        } catch (IllegalArgumentException | IllegalAccessException e) {
            System.out.println(method.getName() + " refused: " + e.getMessage());
        }
    }

    public static void main(String[] args) throws Exception {
        members(Square.class.getAnnotation(Field.class));
        members(new Stand());
        Method[] methods = Square.class.getDeclaredMethods();
        Arrays.sort(methods, Comparator.comparing(Method::getName));
        for (Method method : methods) {
            if (method.isAnnotationPresent(Field.class)) call(new Square(), method);
        }
        for (Method method : Shape.class.getMethods()) {
            if (method.isAnnotationPresent(Field.class)) call(new Square(), method, 1.5);
        }
        Object proxy = Proxy.newProxyInstance(AnnotatedCalls.class.getClassLoader(), new Class<?>[] {Shape.class},
            (self, method, values) -> method.getName().equals("corners") ? (Object) ((Integer) values[0] + 5L)
                : method.getName().equals("wrong") ? (Object) 5 : null);
        methods = Shape.class.getMethods();
        Arrays.sort(methods, Comparator.comparing(Method::getName));
        for (Method method : methods) {
            if (method.getParameterCount() == 0) call(proxy, method);
            else call(proxy, method, 4);
            if (method.getParameterCount() == 1) call(proxy, method, "text");
        }
    }
}
