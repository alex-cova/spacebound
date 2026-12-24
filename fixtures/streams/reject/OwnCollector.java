import java.util.Set;
import java.util.function.BiConsumer;
import java.util.function.BinaryOperator;
import java.util.function.Function;
import java.util.function.Supplier;
import java.util.stream.Collector;
import java.util.stream.Stream;

/** The runtime collects through its own Collector objects only. */
public class OwnCollector implements Collector<String, StringBuilder, String> {
    public Supplier<StringBuilder> supplier() { return () -> new StringBuilder(); }
    public BiConsumer<StringBuilder, String> accumulator() { return (sb, s) -> sb.append(s); }
    public BinaryOperator<StringBuilder> combiner() { return (a, b) -> a; }
    public Function<StringBuilder, String> finisher() { return sb -> sb.toString(); }
    public Set<Characteristics> characteristics() { return Set.of(); }

    public static void main(String[] args) {
        System.out.println(Stream.of("a", "b").collect(new OwnCollector()));
    }
}
