import java.nio.file.Files;
import java.nio.file.Path;
import java.util.AbstractSet;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.NoSuchElementException;
import java.util.Spliterator;
import java.util.Spliterators;
import java.util.TreeMap;
import java.util.function.Consumer;
import java.util.stream.Collectors;
import java.util.stream.Stream;
import java.util.stream.StreamSupport;

/** The stream calls of the Spring container: arrays, iterators, spliterators, sums and files. */
public class StreamPieces {
    record Version(int major, int minor) implements Comparable<Version> {
        @Override
        public int compareTo(Version other) {
            return major != other.major ? Integer.compare(major, other.major) : Integer.compare(minor, other.minor);
        }
    }

    public static void main(String[] args) throws Exception {
        arrays();
        sorted();
        iterators();
        spliterators();
        sums();
        closing();
        files();
    }

    private static void arrays() {
        Object[] objects = Stream.of("a", "b").toArray();
        System.out.println(objects.length + " " + objects.getClass().getSimpleName());
        String[] strings = Stream.of(3, 1, 2).map(n -> "n" + n).toArray(String[]::new);
        System.out.println(String.join(",", strings) + " " + strings.getClass().getSimpleName());
        System.out.println(Stream.empty().toArray(Integer[]::new).length);
        try {
            Object[] wrong = Stream.of("a").toArray(Integer[]::new);
            System.out.println("stored " + wrong.length);
        } catch (ArrayStoreException e) {
            System.out.println("no store");
        }
        try {
            Stream.of("a", "b").toArray(n -> new String[1]);
        } catch (IllegalStateException e) {
            System.out.println("too small");
        }
    }

    private static void sorted() {
        System.out.println(Stream.of("pear", "fig", "apple").sorted().toList());
        System.out.println(Stream.of(5, -1, 3).sorted().skip(1).toList());
        System.out.println(Stream.of(new Version(2, 1), new Version(1, 9), new Version(2, 0)).sorted().toList());
        try {
            Stream.of(new Object(), new Object()).sorted().toList();
        } catch (ClassCastException e) {
            System.out.println("not comparable");
        }
        try {
            Stream.of("a", null).sorted().toList();
        } catch (NullPointerException e) {
            System.out.println("null in order");
        }
    }

    private static void iterators() {
        List<String> trace = new ArrayList<>();
        Iterator<String> it = Stream.of(1, 2, 3, 4)
                .filter(n -> {
                    trace.add("f" + n);
                    return n % 2 == 0;
                })
                .map(n -> "m" + n)
                .iterator();
        System.out.println("built " + trace);
        System.out.println(it.next() + " " + trace);
        System.out.println(it.hasNext() + " " + it.hasNext() + " " + trace);
        System.out.println(it.next() + " " + it.hasNext() + " " + trace);
        try {
            it.next();
        } catch (NoSuchElementException e) {
            System.out.println("end");
        }
        try {
            it.remove();
        } catch (UnsupportedOperationException e) {
            System.out.println(e.getMessage());
        }
        Iterator<Integer> nested = Stream.of(1, 2).flatMap(n -> Stream.of(n, n * 10)).distinct().iterator();
        StringBuilder all = new StringBuilder();
        while (nested.hasNext()) {
            all.append(nested.next()).append(' ');
        }
        System.out.println(all);
        Iterable<String> words = () -> Stream.of("x", "y").iterator();
        for (String word : words) {
            System.out.print(word);
        }
        System.out.println();
    }

    /** Counts down, and has no iterator of its own. */
    static class Countdown implements Spliterator<Integer> {
        private int left;

        Countdown(int left) {
            this.left = left;
        }

        @Override
        public boolean tryAdvance(Consumer<? super Integer> action) {
            if (left == 0) {
                return false;
            }
            action.accept(left--);
            return true;
        }

        @Override
        public Spliterator<Integer> trySplit() {
            return null;
        }

        @Override
        public long estimateSize() {
            return left;
        }

        @Override
        public int characteristics() {
            return ORDERED;
        }
    }

    static class Entries extends AbstractSet<Integer> {
        @Override
        public Iterator<Integer> iterator() {
            return List.of(1, 2, 3).iterator();
        }

        @Override
        public int size() {
            return 3;
        }

        @Override
        public Spliterator<Integer> spliterator() {
            return new Countdown(3);
        }
    }

    private static void spliterators() {
        System.out.println(StreamSupport.stream(new Countdown(4), false).map(n -> n * n).toList());
        System.out.println(StreamSupport.stream(new Countdown(4), false).anyMatch(n -> n == 3));
        Iterator<String> source = List.of("p", "q").iterator();
        System.out.println(StreamSupport.stream(
                Spliterators.spliteratorUnknownSize(source, Spliterator.ORDERED), false).collect(Collectors.joining("-")));
        System.out.println(new Entries().stream().toList() + " " + new ArrayList<>(new Entries()));
        System.out.println(StreamSupport.stream(new ArrayDeque<>(List.of(7, 8)).spliterator(), true).toList());
        Map<String, Integer> map = new TreeMap<>(Map.of("one", 1, "two", 2));
        System.out.println(java.util.Collections.unmodifiableMap(map).entrySet().stream()
                .map(e -> e.getKey() + "=" + e.getValue()).toList());
        Iterable<String> iterable = List.of("i", "j");
        System.out.println(StreamSupport.stream(iterable.spliterator(), false).findFirst());
    }

    private static void sums() {
        System.out.println(Stream.of("a", "bcd", "ef").mapToInt(String::length).sum());
        System.out.println(Stream.<String>empty().mapToInt(String::length).sum());
        System.out.println(Stream.of(Integer.MAX_VALUE, 1).mapToInt(Integer::intValue).sum());
    }

    private static void closing() {
        Stream<String> stream = Stream.of("a").onClose(() -> System.out.println("first"));
        try (Stream<String> mapped = stream.map(s -> s + s).onClose(() -> System.out.println("second"))) {
            System.out.println(mapped.toList());
        }
        stream.close();
        try (Stream<String> failing = Stream.of("a")
                .onClose(() -> { throw new IllegalStateException("one"); })
                .onClose(() -> { throw new IllegalArgumentException("two"); })) {
            System.out.println(failing.findFirst().get());
        } catch (IllegalStateException e) {
            System.out.println(e.getMessage() + " " + e.getSuppressed().length + " " + e.getSuppressed()[0].getMessage());
        }
        Stream<String> closed = Stream.of("a");
        closed.close();
        try {
            closed.toList();
        } catch (IllegalStateException e) {
            System.out.println(e.getMessage());
        }
    }

    private static void files() throws Exception {
        Path root = Files.createTempDirectory("stream-pieces");
        Path sub = Files.createDirectory(root.resolve("sub"));
        Path text = Files.writeString(root.resolve("a.txt"), "one\ntwo\n\nfour");
        Files.writeString(sub.resolve("b.txt"), "x");
        try (Stream<Path> walk = Files.walk(root)) {
            System.out.println(walk.map(p -> root.relativize(p).toString()).sorted().toList());
        }
        try (Stream<Path> list = Files.list(root)) {
            System.out.println(list.map(p -> p.getFileName().toString()).sorted().toList());
        }
        try (Stream<Path> found = Files.find(root, 5, (p, a) -> a.isRegularFile())) {
            System.out.println(found.map(p -> p.getFileName().toString()).sorted().toList());
        }
        try (Stream<String> lines = Files.lines(text)) {
            System.out.println(lines.map(l -> "<" + l + ">").toList());
        }
        Files.delete(sub.resolve("b.txt"));
        Files.delete(sub);
        Files.delete(text);
        Files.delete(root);
    }
}
