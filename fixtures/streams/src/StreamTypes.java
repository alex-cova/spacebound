import java.util.AbstractList;
import java.util.ArrayList;
import java.util.Collection;
import java.util.Comparator;
import java.util.List;
import java.util.function.BiConsumer;
import java.util.function.BinaryOperator;
import java.util.function.Consumer;
import java.util.function.Function;
import java.util.function.Predicate;
import java.util.function.Supplier;
import java.util.stream.Collector;
import java.util.stream.Collectors;
import java.util.stream.Stream;

/**
 * Callbacks written as ordinary classes, so only the stream runtime calls
 * them, and collections that supply their own iteration or their own stream.
 */
public class StreamTypes {
    record Point(int x, int y) {}

    static final class Key {
        final int id;

        Key(int id) {
            this.id = id;
        }

        @Override
        public boolean equals(Object o) {
            return o instanceof Key k && k.id == id;
        }

        @Override
        public int hashCode() {
            return id % 2; // force collisions
        }

        @Override
        public String toString() {
            return "k" + id;
        }
    }

    static final class Even implements Predicate<Integer> {
        public boolean test(Integer i) {
            return i % 2 == 0;
        }
    }

    static final class Twice implements Function<Integer, Integer> {
        public Integer apply(Integer i) {
            return i * 2;
        }
    }

    static final class Down implements Comparator<Integer> {
        public int compare(Integer a, Integer b) {
            return b - a;
        }
    }

    static final class Print implements Consumer<Integer> {
        public void accept(Integer i) {
            System.out.println("print " + i);
        }
    }

    static final class NewBag implements Supplier<Bag> {
        public Bag get() {
            return new Bag();
        }
    }

    static final class Put implements BiConsumer<Bag, Integer> {
        public void accept(Bag bag, Integer i) {
            bag.text += i + ".";
        }
    }

    static final class Merge implements BinaryOperator<Bag> {
        public Bag apply(Bag a, Bag b) {
            return a;
        }
    }

    static final class Show implements Function<Bag, String> {
        public String apply(Bag bag) {
            return "bag:" + bag.text;
        }
    }

    static final class Bag {
        String text = "";
    }

    static final class Range extends AbstractList<Integer> {
        final int n;

        Range(int n) {
            this.n = n;
        }

        public Integer get(int i) {
            return i;
        }

        public int size() {
            return n;
        }
    }

    static final class Loud extends ArrayList<Integer> {
        @Override
        public Stream<Integer> stream() {
            System.out.println("own stream()");
            return super.stream().map(i -> -i);
        }
    }

    public static void main(String[] args) {
        System.out.println(Stream.of(4, 1, 2, 3).filter(new Even()).map(new Twice())
            .sorted(new Down()).toList());
        Stream.of(1, 2).forEach(new Print());
        System.out.println(Stream.of(1, 2, 3).collect(
            Collector.of(new NewBag(), new Put(), new Merge(), new Show())));
        System.out.println(Stream.of(new Point(1, 2), new Point(1, 2), new Point(2, 1))
            .distinct().toList());
        System.out.println(Stream.of(new Key(1), new Key(3), new Key(1), new Key(2), new Key(3))
            .distinct().toList());
        System.out.println(Stream.of(new StringBuilder("sb"), "s").collect(Collectors.joining("+")));
        System.out.println(new Range(5).stream().filter(new Even()).toList());
        Loud loud = new Loud();
        loud.add(1);
        loud.add(2);
        System.out.println(loud.stream().toList());
        Collection<Integer> hidden = loud;
        System.out.println(hidden.stream().toList());
        List<List<Integer>> nested = List.of(List.of(1, 2), List.of(), List.of(3));
        System.out.println(nested.stream().flatMap(l -> l.stream()).toList());
        System.out.println(nested.stream().flatMap(List::stream).toList());
    }
}
