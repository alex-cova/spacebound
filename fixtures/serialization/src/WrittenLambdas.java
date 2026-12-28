import java.io.*;
import java.util.*;
import java.util.function.*;

/** Lambdas and method references in object streams. */
public class WrittenLambdas {
    interface Rule extends Serializable { boolean test(String text, int limit); }

    interface Getter<T, R> extends Function<T, R>, Serializable {}

    static class Shop implements Serializable {
        private static final long serialVersionUID = 1;
        String name = "Rome";

        String getName() {
            return name;
        }

        Supplier<String> greeting(String start) {
            return (Supplier<String> & Serializable) () -> start + " " + name;
        }
    }

    static byte[] write(Object value) throws IOException {
        var bytes = new ByteArrayOutputStream();
        try (var out = new ObjectOutputStream(bytes)) {
            out.writeObject(value);
        }
        return bytes.toByteArray();
    }

    @SuppressWarnings("unchecked")
    static <T> T again(T value) throws Exception {
        byte[] bytes = write(value);
        System.out.println(bytes.length + " " + HexFormat.of().formatHex(bytes));
        try (var in = new ObjectInputStream(new ByteArrayInputStream(bytes))) {
            return (T) in.readObject();
        }
    }

    public static void main(String[] args) throws Exception {
        int more = 2;
        long big = 1L << 33;
        double part = 0.5;
        char mark = 'x';
        boolean on = true;
        float half = 1.5f;
        Rule rule = (text, limit) -> text.length() + more > limit;
        System.out.println(again(rule).test("abc", 4) + " " + again(rule).test("a", 4));
        var all = (Supplier<String> & Serializable) () -> "" + more + big + part + mark + on + half + args.length;
        System.out.println(again(all).get());
        Getter<Shop, String> name = Shop::getName;
        System.out.println(again(name).apply(new Shop()));
        System.out.println(again(new Shop().greeting("Hello")).get());
        Getter<String, Integer> parse = Integer::valueOf;
        System.out.println(again(parse).apply("12"));
        var make = (Supplier<List<String>> & Serializable) ArrayList::new;
        System.out.println(again(make).get());
        var order = (Comparator<String> & Serializable) (a, b) -> b.compareTo(a);
        var map = new TreeMap<String, Integer>(order);
        map.put("a", 1);
        map.put("b", 2);
        System.out.println(again(map));
        System.out.println(again(Comparator.comparing((Function<String, Integer> & Serializable) String::length)).compare("aa", "b"));
        System.out.println(again(Map.Entry.<String, Integer>comparingByValue().reversed()).compare(Map.entry("a", 1), Map.entry("b", 2)));
        try {
            write((Runnable) () -> System.out.println("never"));
        } catch (NotSerializableException e) {
            System.out.println(e.getMessage().startsWith("WrittenLambdas$$Lambda"));
        }
    }
}
