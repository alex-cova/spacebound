import java.io.Serializable;
import java.util.List;
import java.util.function.Function;

/** Lambdas whose method can be called by the descriptor of a method that it overrides. */
public class LambdaBridges {
    interface Reader<T, R> {
        R read(T from);

        default String twice(T from) {
            return read(from) + " " + read(from);
        }
    }

    interface TextReader extends Reader<String, Number> {
        Integer read(String from);
    }

    interface Both<T extends Comparable<T>> extends Reader<T, Object> {
        Object read(T from);
    }

    interface Holder<T> {
        void hold(T value);
    }

    interface IntHolder<T extends Number> extends Holder<T> {
        void hold(T value);
    }

    static <T, R> R through(Reader<T, R> reader, T value) {
        return reader.read(value);
    }

    @SuppressWarnings("unchecked")
    public static void main(String[] args) {
        int more = 2;
        TextReader length = String::length;
        TextReader longer = text -> text.length() + more;
        System.out.println(length.read("abc") + " " + through(length, "abcd") + " " + length.twice("a"));
        System.out.println(longer.read("abc") + " " + through(longer, "abcd") + " " + longer.twice("a"));
        Both<Integer> both = n -> n + 1;
        System.out.println(both.read(1) + " " + through(both, 2) + " " + both.twice(3));
        var kept = (TextReader & Serializable) Integer::valueOf;
        System.out.println(through(kept, "12") + " " + (kept instanceof Serializable));
        IntHolder<Integer> holder = n -> System.out.println("held " + (n + 1));
        holder.hold(4);
        ((Holder<Integer>) holder).hold(5);
        try {
            System.out.println(((Reader<Object, Object>) (Reader<?, ?>) longer).read(List.of()));
        } catch (ClassCastException e) {
            System.out.println("ClassCastException");
        }
        Function<Object, String> plain = String::valueOf;
        System.out.println(plain.andThen(longer::read).apply(1.5));
    }
}
