import java.lang.annotation.Annotation;
import java.lang.annotation.ElementType;
import java.lang.annotation.Inherited;
import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.annotation.Target;
import java.lang.reflect.Method;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.TimeUnit;

/** Annotation values of every kind, defaults, inheritance, and the Object methods of annotations. */
public class Annotations {
    enum Scope { SINGLETON, PROTOTYPE { @Override public String toString() { return "proto"; } } }

    @Retention(RetentionPolicy.RUNTIME)
    @interface Limit {
        int value();
        String unit() default "ms";
    }

    @Retention(RetentionPolicy.RUNTIME)
    @Target({ElementType.TYPE, ElementType.METHOD})
    @interface Component {
        String value() default "";
        String[] names() default {};
        Scope scope() default Scope.SINGLETON;
        Scope[] scopes() default {Scope.PROTOTYPE, Scope.SINGLETON};
        Class<?> type() default Object.class;
        Class<?>[] types() default {String.class, int[].class, long.class, Map.Entry.class};
        Limit limit() default @Limit(5);
        Limit[] limits() default {@Limit(1), @Limit(value = 2, unit = "s")};
        TimeUnit time() default TimeUnit.SECONDS;
        boolean lazy() default true;
        boolean[] flags() default {true, false};
        byte small() default -3;
        byte[] bytes() default {1, -1};
        char letter() default '\'';
        char[] letters() default {'a', '"', '\u00e9'};
        short few() default 300;
        short[] fews() default {-300, 7};
        int count() default -7;
        int[] counts() default {1, 2, 3};
        long many() default 1L << 40;
        long[] manys() default {-1, Long.MAX_VALUE};
        float ratio() default 0.1f;
        float[] ratios() default {1, Float.NaN, Float.NEGATIVE_INFINITY};
        double exact() default 1e100;
        double[] exacts() default {-0.0, 2.5, Double.POSITIVE_INFINITY};
    }

    @Retention(RetentionPolicy.RUNTIME)
    @Inherited
    @interface Marker {
        String value();
    }

    @Retention(RetentionPolicy.RUNTIME)
    @interface Single {
        String[] value() default "only";
    }

    @Component
    @Marker("base \"quoted\" \\ \t\n")
    static class Base {}

    @Component(value = "shop", names = {"a", "b, c"}, scope = Scope.PROTOTYPE, scopes = {}, type = Derived.class,
        types = {}, limit = @Limit(value = 9, unit = "min"), limits = {}, counts = 4, letter = '\u2603')
    static class Derived extends Base {}

    @Marker("own")
    @Single
    static class Overriding extends Base {}

    @Single({"x", "y"})
    void method(@Limit(3) int argument) {}

    static void values(Component component) {
        System.out.println(component.value() + "|" + Arrays.toString(component.names()) + "|" + component.scope()
            + "|" + Arrays.toString(component.scopes()) + "|" + component.type() + "|"
            + Arrays.toString(component.types()) + "|" + component.limit().value() + component.limit().unit());
        for (Limit limit : component.limits()) System.out.println("limit " + limit.value() + " " + limit.unit());
        System.out.println(component.time() + " " + component.lazy() + " " + Arrays.toString(component.flags()) + " "
            + component.small() + " " + Arrays.toString(component.bytes()) + " " + component.letter() + " "
            + Arrays.toString(component.letters()) + " " + component.few() + " " + Arrays.toString(component.fews()));
        System.out.println(component.count() + " " + Arrays.toString(component.counts()) + " " + component.many() + " "
            + Arrays.toString(component.manys()) + " " + component.ratio() + " " + Arrays.toString(component.ratios())
            + " " + component.exact() + " " + Arrays.toString(component.exacts()));
        System.out.println(switch (component.scope()) { case SINGLETON -> "one"; case PROTOTYPE -> "many"; });
    }

    /** The order of members with the same hash is up to the JVM. */
    static String sortedMembers(Annotation annotation) {
        String text = annotation.toString();
        String[] members = text.substring(text.indexOf('(') + 1).split(", ");
        Arrays.sort(members);
        return text.substring(0, text.indexOf('(')) + Arrays.toString(members);
    }

    static String names(Annotation[] annotations) {
        StringBuilder names = new StringBuilder();
        for (Annotation annotation : annotations) names.append(annotation.annotationType().getSimpleName()).append(' ');
        return names.toString();
    }

    public static void main(String[] args) throws Exception {
        Component base = Base.class.getAnnotation(Component.class);
        Component derived = Derived.class.getAnnotation(Component.class);
        values(base);
        values(derived);
        System.out.println(sortedMembers(base));
        System.out.println(sortedMembers(derived));
        System.out.println(Base.class.getAnnotation(Marker.class));

        // A copy of the array each time.
        base.names();
        base.counts()[0] = 99;
        System.out.println(base.counts()[0] + " " + (base.counts() == base.counts()));

        System.out.println(names(Derived.class.getAnnotations()) + "/ " + names(Derived.class.getDeclaredAnnotations()));
        System.out.println(names(Overriding.class.getAnnotations()) + "/ "
            + names(Overriding.class.getDeclaredAnnotations()));
        System.out.println(Derived.class.getAnnotation(Marker.class).value().length() + " "
            + Derived.class.getDeclaredAnnotation(Marker.class) + " " + Derived.class.isAnnotationPresent(Marker.class)
            + " " + Overriding.class.getAnnotation(Marker.class).value()
            + " " + Overriding.class.isAnnotationPresent(Component.class));

        Marker one = Base.class.getAnnotation(Marker.class);
        Marker same = Derived.class.getAnnotation(Marker.class);
        Marker other = Overriding.class.getAnnotation(Marker.class);
        System.out.println(one.equals(same) + " " + (one.hashCode() == same.hashCode()) + " " + one.equals(other)
            + " " + one.equals("text") + " " + one.equals(null) + " " + one.hashCode());
        Limit limit = base.limits()[0];
        System.out.println(limit.hashCode() + " " + limit.equals(base.limits()[0]) + " " + limit.equals(base.limit()));
        System.out.println(base.equals(Base.class.getAnnotation(Component.class)) + " " + base.equals(derived));
        Map<Object, String> byAnnotation = new HashMap<>();
        byAnnotation.put(one, "found");
        System.out.println(byAnnotation.get(same) + " " + byAnnotation.get(other) + " " + List.of(one).contains(same));

        Method method = Annotations.class.getDeclaredMethod("method", int.class);
        Single single = method.getAnnotation(Single.class);
        System.out.println(single + " " + single.hashCode() + " " + Overriding.class.getAnnotation(Single.class));
        System.out.println(method.getParameterAnnotations()[0][0]);

        System.out.println(Component.class.getDeclaredMethod("many").getDefaultValue());
        System.out.println(Arrays.toString((int[]) Component.class.getDeclaredMethod("counts").getDefaultValue()));
        System.out.println(Component.class.getDeclaredMethod("scope").getDefaultValue());
        System.out.println(((Class<?>[]) Component.class.getDeclaredMethod("types").getDefaultValue()).length);
        System.out.println(Limit.class.getDeclaredMethod("value").getDefaultValue());
        System.out.println(method.getDefaultValue());
        System.out.println(names(Component.class.getAnnotations()));
        System.out.println(Component.class.getDeclaredMethod("limit").invoke(derived));

        class Local {}
        System.out.println(Map.Entry[].class.getCanonicalName() + " " + Limit.class.getCanonicalName() + " "
            + Local.class.getCanonicalName() + " " + new Object() {}.getClass().getCanonicalName());
    }
}
