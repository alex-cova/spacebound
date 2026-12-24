import java.util.ArrayList;
import java.util.stream.Collectors;
import java.util.stream.Stream;

/** v9 stream rows. Every source is empty: see fixtures/v9probe/README.md. */
public class StmProbe {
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
        // Only non-null: the empty singletons print identity strings natively.
        System.out.println("list=" + (none().collect(Collectors.toList()) != null));
        System.out.println("set=" + (none().collect(Collectors.toSet()) != null));
    }
}
