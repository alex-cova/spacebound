import java.lang.annotation.Annotation;
import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.reflect.AnnotatedElement;
import java.lang.reflect.Constructor;
import java.lang.reflect.Executable;
import java.lang.reflect.Field;
import java.lang.reflect.InvocationHandler;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Member;
import java.lang.reflect.Method;
import java.lang.reflect.Parameter;
import java.lang.reflect.Proxy;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;

/** Methods, constructors, fields and parameters, also by their supertypes. */
public class Members {
    @Retention(RetentionPolicy.RUNTIME)
    @interface Named {
        String value();
    }

    @Retention(RetentionPolicy.RUNTIME)
    @interface Lazy {}

    interface Greeter {
        String greet(String name);
    }

    record Pair(@Named("first") String left, int right) {}

    static class Service {
        @Named("field") private static final long LIMIT = 3L;
        protected volatile String[] names;

        @Named("ctor")
        public Service(@Named("a") String a, int b, @Lazy @Named("c") Object... c) {}

        private Service() {}

        @Lazy
        public static final int count(int[][] cells, @Lazy String label) { return cells.length; }

        void fail(String message) throws java.io.IOException { throw new java.io.IOException(message); }

        class Inner {
            Inner(@Named("inner") int x) {}
        }
    }

    static void describe(Executable e) {
        System.out.println(e);
        System.out.println(e.getName() + " " + e.getDeclaringClass().getName() + " " + e.getModifiers()
            + " " + e.getParameterCount() + " " + e.isVarArgs() + " " + e.isSynthetic());
        System.out.println(Arrays.toString(e.getParameterTypes()) + " " + Arrays.toString(e.getExceptionTypes())
            + " " + Arrays.toString(e.getGenericParameterTypes()));
        for (Annotation[] annotations : e.getParameterAnnotations()) {
            System.out.print(annotations.length + " ");
        }
        System.out.println();
        for (Parameter p : e.getParameters()) {
            Named named = p.getAnnotation(Named.class);
            System.out.println("  " + p + " | " + p.getName() + " " + p.isNamePresent() + " " + p.getModifiers()
                + " " + p.getType() + " " + p.getParameterizedType().getTypeName() + " " + p.isVarArgs()
                + " " + p.isImplicit() + " " + p.isSynthetic() + " " + (named == null ? "-" : named.value())
                + " " + p.isAnnotationPresent(Lazy.class) + " " + p.getAnnotations().length
                + " " + p.getDeclaringExecutable().equals(e) + " " + p.hashCode());
        }
    }

    static void element(AnnotatedElement element) {
        Named named = element.getAnnotation(Named.class);
        System.out.println((named == null ? "none" : named.value()) + " " + element.getAnnotations().length + " "
            + element.getDeclaredAnnotations().length + " " + element.isAnnotationPresent(Lazy.class));
    }

    static void member(Member member) {
        System.out.println(member.getName() + " " + member.getDeclaringClass() + " " + member.getModifiers()
            + " " + member.isSynthetic());
    }

    public static void main(String[] args) throws Exception {
        Method count = Service.class.getDeclaredMethod("count", int[][].class, String.class);
        Method fail = Service.class.getDeclaredMethod("fail", String.class);
        Constructor<?> constructor = Service.class.getDeclaredConstructor(String.class, int.class, Object[].class);
        Constructor<?> empty = Service.class.getDeclaredConstructor();
        Constructor<?> inner = Service.Inner.class.getDeclaredConstructors()[0];
        Constructor<?> pair = Pair.class.getDeclaredConstructor(String.class, int.class);
        for (Executable e : new Executable[] {count, fail, constructor, empty, inner, pair}) {
            describe(e);
        }

        Field limit = Service.class.getDeclaredField("LIMIT");
        Field names = Service.class.getDeclaredField("names");
        System.out.println(limit + "\n" + names + "\n" + limit.getGenericType() + " " + names.getGenericType());
        for (AnnotatedElement e : new AnnotatedElement[] {
            count, fail, constructor, limit, names, Service.class, constructor.getParameters()[2]}) {
            element(e);
        }
        for (Member m : new Member[] {count, constructor, limit}) {
            member(m);
        }

        // Each lookup answers a new object, equal to the last one.
        Object again = Service.class.getDeclaredMethod("count", int[][].class, String.class);
        Object field = Service.class.getDeclaredField("LIMIT");
        System.out.println(count.equals(again) + " " + again.equals(fail) + " " + (count.hashCode() == again.hashCode())
            + " " + field.equals(limit) + " " + field.equals(count) + " " + constructor.equals(empty));
        Map<Object, String> seen = new HashMap<>();
        seen.put(count, "count");
        seen.put(limit, "limit");
        seen.put(constructor, "constructor");
        seen.put(count.getParameters()[1], "label");
        System.out.println(seen.get(again) + " " + seen.get(field) + " "
            + seen.get(Service.class.getDeclaredConstructor(String.class, int.class, Object[].class)) + " "
            + seen.get(count.getParameters()[1]) + " " + seen.get(count.getParameters()[0]) + " " + seen.get(empty));
        System.out.println(count.hashCode() + " " + limit.hashCode() + " " + constructor.hashCode());

        Object object = count;
        System.out.println((object instanceof Executable) + " " + (object instanceof Member) + " "
            + (object instanceof AnnotatedElement) + " " + (object instanceof Parameter) + " " + object);

        try {
            fail.invoke(new Service(), "broken");
        } catch (InvocationTargetException e) {
            System.out.println(e.getTargetException() + " " + (e.getTargetException() == e.getCause()));
        }

        InvocationHandler handler = (proxy, method, arguments) -> method.getName() + " " + arguments[0];
        Greeter greeter = (Greeter) Proxy.newProxyInstance(
            Members.class.getClassLoader(), new Class<?>[] {Greeter.class}, handler);
        System.out.println(greeter.greet("you") + " " + Proxy.isProxyClass(greeter.getClass()) + " "
            + Proxy.isProxyClass(Greeter.class));
    }
}
