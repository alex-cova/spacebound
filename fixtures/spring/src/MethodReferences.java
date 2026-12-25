import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;
import java.util.function.BiFunction;
import java.util.function.BinaryOperator;
import java.util.function.Function;
import java.util.function.IntFunction;
import java.util.function.IntToLongFunction;
import java.util.function.Predicate;
import java.util.function.Supplier;
import java.util.function.ToIntFunction;
import java.util.function.UnaryOperator;

/** References to JDK methods and constructors, and to methods that take or return primitives. */
public class MethodReferences {
    static long twice(long v) {
        return v * 2;
    }

    static int code(char c) {
        return c;
    }

    static Object id(Object o) {
        return o;
    }

    static Integer len(String s) {
        return s.length();
    }

    static boolean odd(int i) {
        return i % 2 != 0;
    }

    static double half(double d) {
        return d / 2;
    }

    static String show(int a, long b, byte c, float d) {
        return a + " " + b + " " + c + " " + d;
    }

    interface Four {
        String f(Integer a, Long b, Byte c, Float d);
    }

    interface Prim {
        Object f(int i);
    }

    public static void main(String[] a) {
        Function<String, Integer> f = String::length;
        BinaryOperator<Integer> sum = Integer::sum;
        Function<Integer, Long> w = MethodReferences::twice;
        ToIntFunction<String> t = MethodReferences::len;
        Predicate<Integer> p = MethodReferences::odd;
        Prim pr = MethodReferences::id;
        Function<Character, Integer> c = MethodReferences::code;
        UnaryOperator<Double> h = MethodReferences::half;
        Four four = MethodReferences::show;
        IntFunction<Object> boxed = Integer::valueOf;
        Comparator<Integer> cmp = Integer::compare;
        IntToLongFunction wide = MethodReferences::twice;
        System.out.println(
                f.apply("four")
                        + " "
                        + sum.apply(300, 4)
                        + " "
                        + w.apply(21)
                        + " "
                        + t.applyAsInt("abc")
                        + " "
                        + p.test(3)
                        + " "
                        + pr.f(77)
                        + " "
                        + c.apply('A')
                        + " "
                        + h.apply(3.0)
                        + " "
                        + four.f(1, 2L, (byte) 3, 4.5f)
                        + " "
                        + boxed.apply(5)
                        + " "
                        + cmp.compare(2, 1)
                        + " "
                        + wide.applyAsLong(8));
        try {
            sum.apply(null, 1);
        } catch (NullPointerException e) {
            System.out.println("npe");
        }
        try {
            ((BinaryOperator) sum).apply("x", 1);
        } catch (ClassCastException e) {
            System.out.println("cce");
        }
        Function<String, StringBuilder> builder = StringBuilder::new;
        BiFunction<String, Throwable, RuntimeException> failure = RuntimeException::new;
        Supplier<List<String>> list = ArrayList::new;
        List<String> made = list.get();
        made.add(builder.apply("ab").reverse().toString());
        System.out.println(made + " " + failure.apply("text", null).getMessage());
        Supplier<Integer> bound = "bound"::length;
        Function<Object, String> text = String::valueOf;
        UnaryOperator<String> trim = String::trim;
        System.out.println(bound.get() + text.apply(1.5) + trim.apply(" t "));
        Map<String, Integer> m = new HashMap<>();
        for (String s : "a b a c a b".split(" ")) m.merge(s, 1, Integer::sum);
        System.out.println(new TreeMap<>(m));
    }
}
