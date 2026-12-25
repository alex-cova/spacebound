import java.io.IOException;
import java.lang.annotation.Annotation;
import java.lang.reflect.AnnotatedType;
import java.lang.reflect.Constructor;
import java.lang.reflect.Executable;
import java.lang.reflect.Field;
import java.lang.reflect.GenericArrayType;
import java.lang.reflect.GenericDeclaration;
import java.lang.reflect.Method;
import java.lang.reflect.Parameter;
import java.lang.reflect.ParameterizedType;
import java.lang.reflect.Type;
import java.lang.reflect.TypeVariable;
import java.lang.reflect.WildcardType;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collection;
import java.util.Comparator;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.function.Function;
import java.util.function.Supplier;
import java.util.regex.Pattern;

/** Reads generic signatures. Needs metadata of the members. */
public class GenericTypes {
    interface Store<K, V extends Number & Comparable<V>> {
        V find(K key);
    }

    static class Base<T> {
        protected T value;
        List<? extends T>[] arrays;

        class Inner<U> {
            Map<T, U> both;
        }
    }

    static class Names extends Base<List<String>> implements Store<String, Integer>, Comparable<Names> {
        Map<String, List<? super Integer>> map;
        List raw;
        int plain;
        Base<String>.Inner<Long> inner;

        <X extends IOException> Names(List<X> list, int number) throws X {}

        Names() {}

        @Override
        public Integer find(String key) {
            return 1;
        }

        @Override
        public int compareTo(Names other) {
            return 0;
        }

        public <E extends Comparable<? super E>, X extends Exception> E max(List<? extends E> all, E[] rest, long n)
                throws X, IOException {
            return null;
        }
    }

    enum Color { RED }

    record Pair<A, B>(A first, List<B> second) {}

    static String describe(Type type) {
        String kind = type instanceof Class ? "class"
                : type instanceof ParameterizedType ? "parameterized"
                : type instanceof TypeVariable ? "variable"
                : type instanceof WildcardType ? "wildcard"
                : type instanceof GenericArrayType ? "array" : "other";
        return kind + " " + type.getTypeName();
    }

    static void print(String title, Type... types) {
        System.out.println(title);
        for (Type type : types) {
            System.out.println("  " + describe(type));
        }
    }

    static void variables(String title, GenericDeclaration declaration) {
        System.out.println(title);
        for (TypeVariable<?> variable : declaration.getTypeParameters()) {
            System.out.println("  " + variable.getName() + " " + Arrays.toString(variable.getBounds()) + " "
                    + (variable.getGenericDeclaration() == declaration || variable.getGenericDeclaration().equals(declaration)));
        }
    }

    static void nesting() throws Exception {
        Object anonymous = new Object() {};
        class Local<L> {
            L value;
        }
        for (Class<?> each : new Class<?>[] {GenericTypes.class, Names.class, Base.Inner.class, anonymous.getClass(),
                Local.class, int.class, String.class, Names[].class}) {
            System.out.println(each.getName() + " " + each.isMemberClass() + " " + each.isLocalClass() + " "
                    + each.isAnonymousClass() + " " + each.getEnclosingClass() + " " + each.getDeclaringClass());
        }
        System.out.println(anonymous.getClass().getEnclosingMethod().getName());
        for (Class<?> each :
                new Class<?>[] {
                    Object.class, Annotation.class, Deprecated.class, List.class, Set.class, Boolean.class,
                    Character.class, Number.class, Enum.class, CharSequence.class, Locale.class, Thread.class,
                    Throwable.class, Parameter.class, String.class, Integer.class, Class.class, Field.class, Executable.class,
                    TypeVariable.class, AnnotatedType.class, Pattern.class
                }) {
            System.out.println(each.getName() + " " + Arrays.toString(each.getInterfaces()));
            for (Class<?> parent : each.getInterfaces()) {
                System.out.print(parent.isAssignableFrom(each) + " ");
            }
            System.out.println(Collection.class.isAssignableFrom(each) + " " + each.isSealed());
        }
        System.out.println(Shape.class.isSealed() + " " + Dot.class.isSealed() + " " + Shape.class.getModifiers());
        for (Class<?> each : new Class<?>[] {GenericTypes.class, Base.class, Local.class, int[].class}) {
            System.out.println(Arrays.toString(each.getDeclaredClasses()));
        }
        System.out.println(Local.class.getEnclosingMethod() + " " + Local.class.getEnclosingConstructor());
        print("local field", Local.class.getDeclaredField("value").getGenericType());
    }

    sealed interface Shape permits Dot {}

    record Dot() implements Shape {}

    public static void main(String[] args) throws Exception {
        for (Class<?> each : new Class<?>[] {Store.class, Base.class, Names.class, Pair.class, Color.class,
                List.class, ArrayList.class, Object.class, int.class, String[].class, Comparator.class}) {
            variables(each.getName(), each);
            Type parent = each.getGenericSuperclass();
            print("  extends", parent == null ? new Type[0] : new Type[] {parent});
        }
        print("interfaces", Names.class.getGenericInterfaces());
        print("interfaces", GenericTypes.class.getGenericInterfaces());

        for (String name : List.of("map", "raw", "plain", "inner")) {
            print(name, Names.class.getDeclaredField(name).getGenericType());
        }
        print("value", Base.class.getDeclaredField("value").getGenericType());
        Field arrays = Base.class.getDeclaredField("arrays");
        print("arrays", arrays.getGenericType());
        Type component = ((GenericArrayType) arrays.getGenericType()).getGenericComponentType();
        Type argument = ((ParameterizedType) component).getActualTypeArguments()[0];
        print("bounds", ((WildcardType) argument).getUpperBounds());
        print("lower", ((WildcardType) argument).getLowerBounds());
        print("both", Base.Inner.class.getDeclaredField("both").getGenericType());

        ParameterizedType map = (ParameterizedType) Names.class.getDeclaredField("map").getGenericType();
        print("map parts", map.getRawType(), map.getActualTypeArguments()[0], map.getActualTypeArguments()[1]);
        System.out.println(map.getOwnerType() + " " + map.equals(Names.class.getDeclaredField("map").getGenericType())
                + " " + (map.hashCode() == Names.class.getDeclaredField("map").getGenericType().hashCode()));

        Method max = Names.class.getMethod("max", List.class, Comparable[].class, long.class);
        variables("max", max);
        print("returns", max.getGenericReturnType());
        print("takes", max.getGenericParameterTypes());
        print("throws", max.getGenericExceptionTypes());
        print("parameter", max.getParameters()[0].getParameterizedType());
        Method find = Names.class.getMethod("find", String.class);
        variables("find", find);
        print("find", find.getGenericReturnType(), find.getGenericParameterTypes()[0]);
        System.out.println(find.getGenericExceptionTypes().length);
        Constructor<?> constructor = Names.class.getDeclaredConstructor(List.class, int.class);
        variables("constructor", constructor);
        print("takes", constructor.getGenericParameterTypes());
        print("throws", constructor.getGenericExceptionTypes());
        print("component", Pair.class.getRecordComponents()[1].getGenericType());

        TypeVariable<?> first = Base.class.getTypeParameters()[0];
        System.out.println(first.equals(Base.class.getDeclaredField("value").getGenericType()) + " " + first);
        nesting();
        Supplier<String> supplier = () -> "x";
        Function<String, String> function = String::trim;
        System.out.println(supplier.getClass().isAnonymousClass() + " " + function.getClass().getEnclosingClass());
    }
}
