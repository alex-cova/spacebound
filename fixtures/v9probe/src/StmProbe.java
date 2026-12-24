import java.util.ArrayList;
import java.util.Spliterator;
import java.util.function.Consumer;
import java.util.stream.Collectors;
import java.util.stream.Stream;
import java.util.stream.StreamSupport;

/** v9 stream rows. Every source is empty: see fixtures/v9probe/README.md. */
public class StmProbe {
    static class Nothing implements Spliterator<String> {
        public boolean tryAdvance(Consumer<? super String> action) {
            return false;
        }

        public Spliterator<String> trySplit() {
            return null;
        }

        public long estimateSize() {
            return 0;
        }

        public int characteristics() {
            return 0;
        }
    }

    static Stream<String> none() {
        return Stream.empty();
    }

    public static void main(String[] args) {
        System.out.println("join=" + none().collect(Collectors.joining(",")));
        System.out.println("any=" + none().anyMatch(s -> true) + "," + none().allMatch(s -> false));
        System.out.println("first=" + none().findFirst().toString());
        System.out.println("tocol=" + none().collect(Collectors.toCollection(ArrayList::new)));
        System.out.println("pass=" + none().skip(1).distinct().flatMap(s -> Stream.of(s))
            .findFirst().isPresent());
        System.out.println("of=" + Stream.of(new String[0]).findFirst().isPresent());
        System.out.println("support=" + StreamSupport.stream(new Nothing(), false)
            .findFirst().isPresent());
        // Only non-null: the empty singletons print identity strings natively.
        System.out.println("list=" + (none().collect(Collectors.toList()) != null));
        System.out.println("set=" + (none().collect(Collectors.toSet()) != null));
    }
}
