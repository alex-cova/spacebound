import java.lang.annotation.Annotation;
import java.lang.annotation.ElementType;
import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.annotation.Target;
import java.lang.reflect.AnnotatedElement;
import java.lang.reflect.AnnotatedType;
import java.lang.reflect.Constructor;
import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Method;
import java.lang.reflect.Parameter;
import java.lang.reflect.Proxy;
import java.lang.reflect.RecordComponent;

/** Annotations on types, record components, and the handler of a proxy. */
public class TypeAnnotations {
    @Retention(RetentionPolicy.RUNTIME)
    @Target(ElementType.TYPE_USE)
    @interface Nullable {}

    @Retention(RetentionPolicy.RUNTIME)
    @Target(ElementType.TYPE_USE)
    @interface Unit {
        String value();
    }

    static class Outer {
        class Inner {
            Inner(@Nullable String text, Outer plain) {}
        }

        static class Nested {}

        @Nullable String text;
        String plain;
        @Nullable Inner inner;
        @Nullable Nested nested;
        Outer.@Nullable Nested qualified;
        @Nullable Outer.Inner around;
        @Nullable String[] elements;
        String @Nullable [] array;
        @Unit("ms") long delay;

        Outer(@Nullable String a, String b, @Unit("kg") int c) {}

        @Nullable String find(String key, @Nullable Object fallback) {
            @Nullable String local = key;
            return local;
        }

        void nothing() {}
    }

    record Point(int x, String name, Outer[] rest) {
        static final int ZERO = 0;
    }

    record Nothing() {}

    interface Greeter {
        String greet(String name);
    }

    static void show(String label, AnnotatedType type) {
        System.out.print(label + ": " + type.getType().getTypeName() + " " + type.isAnnotationPresent(Nullable.class));
        for (Annotation annotation : type.getAnnotations()) {
            System.out.print(" " + annotation.annotationType().getSimpleName());
        }
        Unit unit = type.getAnnotation(Unit.class);
        System.out.println(unit == null ? "" : " " + unit.value());
    }

    static boolean marked(AnnotatedElement element) {
        return element.isAnnotationPresent(Nullable.class);
    }

    static void numbers(String text) {
        try {
            System.out.println(Float.valueOf(text) + " " + Double.valueOf(text));
        } catch (NumberFormatException e) {
            System.out.println(e.getMessage());
        }
    }

    public static void main(String[] args) throws Exception {
        for (String name : new String[] {
                "text", "plain", "inner", "nested", "qualified", "around", "elements", "array", "delay"}) {
            show(name, Outer.class.getDeclaredField(name).getAnnotatedType());
        }
        Method find = Outer.class.getDeclaredMethod("find", String.class, Object.class);
        show("result", find.getAnnotatedReturnType());
        show("void", Outer.class.getDeclaredMethod("nothing").getAnnotatedReturnType());
        for (Parameter parameter : find.getParameters()) {
            show("parameter", parameter.getAnnotatedType());
        }
        for (Class<?> type : new Class<?>[] {Outer.class, Outer.Inner.class}) {
            for (Constructor<?> constructor : type.getDeclaredConstructors()) {
                for (Parameter parameter : constructor.getParameters()) {
                    show(type.getSimpleName(), parameter.getAnnotatedType());
                }
            }
        }
        System.out.println(marked(find) + " " + marked(find.getAnnotatedReturnType()));

        for (Class<?> type : new Class<?>[] {Point.class, Nothing.class, Outer.Nested.class, Record.class, int.class}) {
            RecordComponent[] components = type.getRecordComponents();
            System.out.println(type.isRecord() + " " + (components == null ? "none" : components.length));
        }
        Point point = new Point(3, "three", null);
        for (RecordComponent component : Point.class.getRecordComponents()) {
            Method accessor = component.getAccessor();
            System.out.println(component.getName() + " " + component.getType() + " "
                + component.getDeclaringRecord().getName() + " " + accessor.invoke(point));
        }

        InvocationHandler handler = (proxy, method, arguments) -> method.getName() + " " + arguments[0];
        Object proxy = Proxy.newProxyInstance(
            TypeAnnotations.class.getClassLoader(), new Class<?>[] {Greeter.class}, handler);
        System.out.println(((Greeter) proxy).greet("Ada") + " " + (Proxy.getInvocationHandler(proxy) == handler));
        try {
            Proxy.getInvocationHandler("text");
        } catch (IllegalArgumentException e) {
            System.out.println(e.getMessage());
        }

        numbers("1.5");
        numbers(" -2e3 ");
        numbers("NaN");
        numbers("one");
        numbers("");
    }
}
