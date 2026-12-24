import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.stream.Collectors;
import java.util.stream.Stream;

/** Laziness, callback order, short-circuiting, reuse, and exceptions. */
public class StreamOrder {
    static final StringBuilder log = new StringBuilder();

    static <T> T note(String tag, T value) {
        log.append(tag).append(value).append(' ');
        return value;
    }

    static void flush(String name, Object result) {
        System.out.println(name + " = " + result + " | " + log);
        log.setLength(0);
    }

    static Stream<Integer> three() {
        return Stream.of(1, 2, 3).map(i -> note("s", i));
    }

    static void order() {
        Stream<Integer> lazy = three().filter(i -> note("f", i) > 0);
        flush("nothing runs early", "-");
        flush("interleaved", lazy.map(i -> note("m", i)).toList());
        flush("sorted is a barrier",
            three().sorted((a, b) -> b - a).map(i -> note("m", i)).toList());
        flush("skip still maps", three().skip(2).map(i -> note("m", i)).toList());
        flush("any stops", three().anyMatch(i -> note("t", i) == 2));
        flush("all stops", three().allMatch(i -> note("t", i) < 2));
        flush("first stops", three().filter(i -> i > 1).findFirst());
        flush("sorted then first",
            three().sorted((a, b) -> b - a).map(i -> note("m", i)).findFirst());
        flush("flatMap then first", three()
            .flatMap(i -> Stream.of(i * 10, i * 10 + 1).map(j -> note("n", j)))
            .filter(j -> j > 10).findFirst());
        flush("nested flatMap then first", Stream.of(1, 2)
            .flatMap(i -> Stream.of(i, i + 1).map(j -> note("a", j))
                .flatMap(j -> Stream.of(j, j * 2).map(k -> note("b", k))))
            .findFirst());
        flush("nested sorted then any", Stream.of(1, 2)
            .flatMap(i -> Stream.of(3, 1, 2).sorted((a, b) -> a - b).map(j -> note("n", j)))
            .anyMatch(j -> j == 2));
        flush("empty match", Stream.empty().anyMatch(i -> note("t", true)));
    }

    static void lateBinding() {
        List<String> list = new ArrayList<>();
        list.add("a");
        Stream<String> stream = list.stream();
        list.add("late");
        System.out.println("late list " + stream.toList());
        String[] array = {"x", "y"};
        Stream<String> fromArray = Arrays.stream(array);
        array[1] = "changed";
        System.out.println("late array " + fromArray.toList());
    }

    interface Action {
        Object run();
    }

    static void expect(String name, Action action) {
        try {
            System.out.println(name + " returned " + action.run());
        } catch (RuntimeException e) {
            System.out.println(name + " threw " + e.getClass().getName() + ": " + e.getMessage());
        }
        if (log.length() > 0) {
            flush(name, "-");
        }
    }

    static void failures() {
        Stream<String> used = Stream.of("a", "b");
        used.toList();
        expect("consumed twice", () -> used.toList());
        Stream<String> linked = Stream.of("a", "b");
        Stream<String> next = linked.skip(1);
        expect("linked twice", () -> linked.map(s -> s));
        expect("still usable", () -> next.toList());
        Stream<String> same = Stream.of("a", "b");
        same.skip(0);
        expect("skip zero does not link", () -> same.toList());
        Stream<Integer> shared = Stream.of(7);
        expect("flatMap reuses a stream", () -> Stream.of(1, 2).flatMap(i -> shared).toList());
        expect("negative skip", () -> Stream.of("a").skip(-3));
        expect("null filter", () -> Stream.of("a").filter(null));
        expect("null map", () -> Stream.of("a").map(null));
        expect("null flatMap", () -> Stream.of("a").flatMap(null));
        expect("null comparator", () -> Stream.of("a").sorted(null));
        expect("null predicate", () -> Stream.of("a").anyMatch(null));
        expect("null collector", () -> Stream.of("a").collect((java.util.stream.Collector<String, ?, String>) null));
        try {
            Arrays.stream((String[]) null);
        } catch (NullPointerException e) {
            System.out.println("null array throws"); // the message depends on the JDK build
        }
        expect("null first", () -> Stream.of((String) null).findFirst());
        expect("null delimiter", () -> Stream.of("a").collect(Collectors.joining(null)));
        expect("callback throws", () -> three().map(i -> {
            if (i == 2) {
                throw new IllegalArgumentException("at " + i);
            }
            return note("m", i);
        }).toList());
        expect("match throws", () -> three().anyMatch(i -> {
            throw new IllegalArgumentException("test");
        }));
        expect("comparator throws", () -> three().sorted((a, b) -> {
            throw new IllegalArgumentException("compare");
        }).map(i -> note("m", i)).toList());
        expect("nested throws", () -> three().flatMap(i -> Stream.of(i).map(j -> 6 / (j - 2))).toList());
        expect("collector throws", () -> three().collect(Collectors.toCollection(() -> {
            throw new IllegalArgumentException("supplier");
        })));
    }

    public static void main(String[] args) {
        order();
        lateBinding();
        failures();
    }
}
