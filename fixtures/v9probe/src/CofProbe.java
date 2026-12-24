import java.util.ArrayList;
import java.util.stream.Collector;
import java.util.stream.Stream;

/** v9 `Collector.of` rows: IDENTITY_FINISH must skip the finisher. */
public class CofProbe {
    public static void main(String[] args) {
        Collector<String, ArrayList<String>, ArrayList<String>> identity = Collector.of(
            ArrayList::new, (l, s) -> l.add(s), (a, b) -> a, x -> null,
            Collector.Characteristics.IDENTITY_FINISH);
        Collector<String, ArrayList<String>, ArrayList<String>> finished = Collector.of(
            ArrayList::new, (l, s) -> l.add(s), (a, b) -> a, x -> x);
        System.out.println("of=" + Stream.<String>empty().collect(identity));
        System.out.println("ofFin=" + Stream.<String>empty().collect(finished));
    }
}
