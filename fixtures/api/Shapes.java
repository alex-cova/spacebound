import java.io.IOException;
import java.io.Serializable;
import java.lang.annotation.ElementType;
import java.lang.annotation.Inherited;
import java.lang.annotation.Repeatable;
import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.annotation.Target;
import java.lang.reflect.AnnotatedType;
import java.lang.reflect.Constructor;
import java.lang.reflect.Executable;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.lang.reflect.Parameter;
import java.lang.reflect.RecordComponent;
import java.lang.reflect.Type;
import java.lang.reflect.TypeVariable;
import java.util.List;
import java.util.Map;

/** Classes to reflect on, and their members by name. */
@SuppressWarnings("unused")
public class Shapes {
    @Retention(RetentionPolicy.RUNTIME)
    @Target(ElementType.TYPE_USE)
    public @interface Use {
        String value() default "";
    }

    @Retention(RetentionPolicy.RUNTIME)
    public @interface Mark {
        String value() default "none";

        int[] numbers() default {1, 2};
    }

    @Retention(RetentionPolicy.RUNTIME)
    @Repeatable(Tags.class)
    public @interface Tag {
        String value();
    }

    @Retention(RetentionPolicy.RUNTIME)
    public @interface Tags {
        Tag[] value();
    }

    @Inherited
    @Retention(RetentionPolicy.RUNTIME)
    public @interface Kept {}

    public interface Shape<T extends @Use("bound") Number & @Use("second") Comparable<T>> {
        default String label() {
            return "shape";
        }

        T size();
    }

    @Kept
    @Mark("base")
    public abstract static class Base<T> implements Serializable {
        public static final int COUNT = 3;
        protected T held;
        long hidden = 5;

        protected Base() {}

        public T held() {
            return held;
        }

        protected abstract int corners();
    }

    @Mark(numbers = {})
    @Tag("one")
    @Tag("two")
    public static class Round extends @Use("super") Base<@Use("argument") String> implements @Use("interface") Shape<Integer> {
        public @Use("field") String name = "round";
        @Mark
        private List<@Use("element") String> names = List.of("a");
        public @Use("item") int @Use("array") [] sizes = {1, 2};
        public Map<String, ? extends @Use("wild") Number> wild;
        volatile long total = 7;
        transient short small = 3;
        public static double ratio = 0.5;
        public static boolean isFlat;
        public char letter = 'c';
        public byte tiny = 1;
        public float part = 1.5f;

        public Round() {}

        public @Use("made") Round(@Mark("parameter") String name, @Use("count") int... sizes) throws @Use("thrown") IOException {
            this.name = name;
            this.sizes = sizes;
        }

        private Round(Round other) {
            this.name = other.name;
        }

        @Override
        public Integer size() {
            return sizes.length;
        }

        @Override
        protected int corners() {
            return 0;
        }

        @Deprecated
        @Tag("pick")
        public final synchronized <E extends Exception & Runnable> @Use("result") E pick(
                E first, List<? super @Use("low") Integer> list, @Mark("last") Object... rest) throws E, @Use("io") IOException {
            return first;
        }

        public void on(@Use("receiver") Round this, long wide, boolean flag) {}

        private static String secret(String text) {
            return text + "!";
        }

        public static int fail(int code) {
            throw new IllegalArgumentException("code " + code);
        }

        public class Inner {
            public Inner(@Use("outer") String text) {}

            public class Deep {}
        }

        private static class Hidden {}
    }

    public record Pair<A>(@Mark("left") A left, @Use("right") int right, String... rest) {}

    public enum Size {
        SMALL, LARGE {
            @Override
            int factor() {
                return 2;
            }
        };

        int factor() {
            return 1;
        }
    }

    public sealed interface Closed permits One, Two {}

    public static final class One implements Closed {}

    public static non-sealed class Two implements Closed {}

    public static final Object ANONYMOUS = new Object() {
        int inside;
    };

    public static Class<?> local() {
        class Local {
            void run() {}
        }
        return new Local().getClass();
    }

    public static Method method(Class<?> type, String name) {
        for (Method each : type.getDeclaredMethods()) {
            if (each.getName().equals(name) && !each.isBridge()) {
                return each;
            }
        }
        throw new IllegalArgumentException(name);
    }

    public static Method method(String name) {
        return method(Round.class, name);
    }

    public static Field field(String name) throws NoSuchFieldException {
        return Round.class.getDeclaredField(name);
    }

    public static Constructor<?> maker(Class<?>... parameters) throws NoSuchMethodException {
        return Round.class.getDeclaredConstructor(parameters);
    }

    public static Parameter parameter(Executable member, int index) {
        return member.getParameters()[index];
    }

    public static RecordComponent part(int index) {
        return Pair.class.getRecordComponents()[index];
    }

    public static AnnotatedType of(String field) throws NoSuchFieldException {
        return field(field).getAnnotatedType();
    }

    public static <T extends Type> T type(String field) throws NoSuchFieldException {
        @SuppressWarnings("unchecked")
        T type = (T) field(field).getGenericType();
        return type;
    }

    public static TypeVariable<?> variable(int index) {
        return List.<TypeVariable<?>>of(Shape.class.getTypeParameters()[0], Base.class.getTypeParameters()[0],
                method("pick").getTypeParameters()[0]).get(index);
    }
}
