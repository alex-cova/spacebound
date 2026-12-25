import java.io.PrintStream;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.TreeMap;
import java.util.function.Consumer;
import java.util.function.IntConsumer;
import java.util.stream.Stream;

/** System.out and System.err used as objects. */
public class StreamObjects {
    static PrintStream unset;
    static final PrintStream FIELD = System.out;

    static void to(PrintStream out, String text) {
        out.println(text);
    }

    static PrintStream choose(boolean errors) {
        return errors ? System.err : System.out;
    }

    static void attempt(String name, Runnable body) {
        try {
            body.run();
            System.out.println(name + " ran");
        } catch (NullPointerException e) {
            System.out.println(name + " threw NullPointerException");
        }
    }

    public static void main(String[] args) {
        List.of("a", "b").forEach(System.out::println);
        new ArrayList<>(List.of(1, 2)).forEach(System.out::println);
        Stream.of("x", "y").map(String::toUpperCase).forEach(System.out::println);
        List.of(0, 1, 2).forEach(System.out::print);
        System.out.println();
        new TreeMap<>(Map.of("k", 1)).entrySet().forEach(System.out::println);
        Consumer<Object> object = System.out::println;
        object.accept(null);
        IntConsumer number = System.err::println;
        number.accept(3);
        Consumer<String> later = FIELD::println;
        later.accept("field");
        to(Objects.requireNonNull(System.out), "required");
        to(Objects.requireNonNull(System.err, "message"), "required");
        to(Objects.requireNonNullElse(unset, System.out), "else");
        to(choose(false), "chosen");
        to(choose(true), "chosen");
        System.out.println((System.out != null) + " " + (System.err == null) + " " + (System.out == System.err)
            + " " + (FIELD == System.out) + " " + (unset == null));
        System.out.println(System.out.equals(FIELD) + " " + System.out.equals(System.err) + " "
            + (System.out.hashCode() == FIELD.hashCode()));
        synchronized (System.out) {
            System.out.println("locked");
        }
        Object[] streams = {System.out, System.err, null};
        System.out.println((streams[0] == FIELD) + " " + String.valueOf(streams[0]).startsWith("java.io.PrintStream@")
            + " " + streams[2]);
        attempt("println", () -> unset.println("lost"));
        attempt("print", () -> unset.print(1));
        attempt("flush", () -> unset.flush());
        attempt("reference", () -> List.of(1).forEach(unset::println));
        attempt("trace", () -> new IllegalStateException().printStackTrace(unset));
        new IllegalStateException("trace").printStackTrace(System.out);
        System.gc();
        later.accept("after gc");
    }
}
