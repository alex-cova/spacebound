import java.util.function.BiFunction;
import java.util.function.Consumer;
import java.util.function.Function;
import java.util.function.Predicate;
import java.util.function.Supplier;

/// Metafactory closures: method references, captures, primitives, and throws.
public class LambdaHooks {
    interface IntOp {
        int apply(int x, int y);
    }

    public static void main(String[] args) {
        Function<String, String> bang = LambdaHooks::bang;
        System.out.println(bang.apply("hi"));

        Function<String, String> q = s -> s + "?";
        System.out.println(q.apply("ok"));

        String cap = "x";
        Function<String, String> c = s -> s + cap;
        System.out.println(c.apply("y"));

        Predicate<String> one = s -> s.length() == 1;
        System.out.println(one.test("a"));
        System.out.println(one.test("ab"));

        StringBuilder sb = new StringBuilder("a");
        Consumer<StringBuilder> z = b -> b.append('z');
        z.accept(sb);
        System.out.println(sb.toString());

        Supplier<String> sup = () -> "s";
        System.out.println(sup.get());

        BiFunction<String, String, String> cat = (a, b) -> a + b;
        System.out.println(cat.apply("p", "q"));

        Supplier<Box> mk = Box::new;
        System.out.println(mk.get().label());

        Box box = new Box("L");
        Supplier<String> bound = () -> box.label();
        System.out.println(bound.get());

        Function<Box, String> unbound = Box::label;
        System.out.println(unbound.apply(new Box("U")));

        Named named = new Box("N");
        Function<Named, String> iface = Named::name;
        System.out.println(iface.apply(named));

        System.out.println(same() == same());
        System.out.println(cap("a") == cap("b"));

        IntOp add = (x, y) -> x + y;
        System.out.println(add.apply(2, 3));

        Function<String, String> boom = s -> {
            throw new IllegalArgumentException("no");
        };
        try {
            boom.apply("z");
            System.out.println("threw-not");
        } catch (IllegalArgumentException e) {
            System.out.println(e.getMessage());
        }

        Box none = null;
        try {
            Supplier<String> npe = () -> none.label();
            npe.get();
            System.out.println("npe-not");
        } catch (NullPointerException e) {
            System.out.println("npe");
        }
    }

    static Supplier<Object> same() {
        return () -> "id";
    }

    static Function<String, String> cap(String v) {
        return s -> s + v;
    }

    static String bang(String s) {
        return s + "!";
    }
}

interface Named {
    String name();
}

class Box implements Named {
    String label;

    Box() {
        this.label = "empty";
    }

    Box(String label) {
        this.label = label;
    }

    String label() {
        return label;
    }

    public String name() {
        return label;
    }
}
