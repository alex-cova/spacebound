import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.function.Function;
import java.util.stream.Collectors;
import java.util.stream.IntStream;
import java.util.stream.Stream;

/**
 * One unsupported stream call per method. The build must fail and name each
 * of them; check-streams.sh reads the method names from this file.
 */
public class StreamRejects {
    static final List<String> LIST = new ArrayList<>();

    static Object count() { return Stream.of("a").count(); }
    static Object limit() { return Stream.of("a").limit(1); }
    static Object peek() { return Stream.of("a").peek(s -> { }); }
    static Object noneMatch() { return Stream.of("a").noneMatch(s -> true); }
    static Object reduce() { return Stream.of("a").reduce("", (a, b) -> a + b); }
    static Object parallel() { return Stream.of("a").parallel(); }
    static Object collect3() {
        return Stream.of("a").collect(() -> new ArrayList<String>(), (l, s) -> l.add(s), (a, b) -> { });
    }
    static Object concat() { return Stream.concat(Stream.of("a"), Stream.of("b")); }
    static Object iterate() { return Stream.iterate(1, i -> i + 1); }
    static Object average() { return Stream.of("a").mapToInt(s -> s.length()).average(); }
    static Object range() { return IntStream.range(0, 3); }
    static Object parallelStream() { return LIST.parallelStream(); }
    static Object parallelStreamRef() {
        Function<List<String>, Stream<String>> f = List::parallelStream;
        return f.apply(LIST);
    }
    static Object arraysInt() { return Arrays.stream(new int[] {1}); }
    static Object arraysRange() { return Arrays.stream(new String[] {"a"}, 0, 1); }
    static Object joining3() { return Stream.of("a").collect(Collectors.joining(",", "[", "]")); }
    static Object groupingBy() { return Stream.of("a").collect(Collectors.groupingBy(s -> s)); }

    public static void main(String[] args) {
        count(); limit(); peek(); noneMatch(); reduce();
        parallel(); collect3(); concat(); iterate(); range(); average();
        parallelStream(); parallelStreamRef(); arraysInt(); arraysRange();
        joining3(); groupingBy();
    }
}
