import java.util.ArrayList;
import java.util.List;
import java.util.Spliterator;

/** The JVM would stream this list through its spliterator, not its iterator. */
public class OwnSpliterator extends ArrayList<String> {
    @Override
    public Spliterator<String> spliterator() {
        return List.of("from", "spliterator").spliterator();
    }

    public static void main(String[] args) {
        List<String> list = new OwnSpliterator();
        System.out.println(list.stream().toList());
    }
}
