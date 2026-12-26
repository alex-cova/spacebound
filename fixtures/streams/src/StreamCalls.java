import java.util.*;
import java.util.function.*;
import java.util.stream.*;

/** Operations and collectors of streams, also of numbers, and calls that throw. */
public class StreamCalls {
    record P(String n, int a, String c) {
    }

    static void print(Object o) {
        System.out.println(o);
    }

    static void attempt(Supplier<Object> s) {
        try {
            print(s.get());
        } catch (Throwable e) {
            print(e);
        }
    }

    public static void main(String[] args) {
        List<P> l = List.of(
                new P("Ann", 30, "X"), new P("Bob", 20, "Y"), new P("Cid", 25, "X"), new P("Dee", 20, "Z"));
        print(l.stream().collect(Collectors.toMap(P::n, P::a)));
        print(l.stream().collect(Collectors.toMap(P::c, P::a, Integer::sum, TreeMap::new)));
        attempt(() -> l.stream().collect(Collectors.toMap(P::c, P::a)));
        print(l.stream().collect(Collectors.groupingBy(P::c, TreeMap::new, Collectors.counting())));
        print(l.stream().collect(
                Collectors.groupingBy(P::a, Collectors.mapping(P::n, Collectors.joining("/", "<", ">")))));
        print(l.stream().collect(Collectors.partitioningBy(x -> x.a() > 22)));
        print(l.stream().collect(Collectors.averagingInt(P::a)) + " "
                + l.stream().collect(Collectors.summingInt(P::a)));
        print(l.stream().collect(Collectors.summarizingDouble(P::a)));
        print(l.stream().collect(Collectors.teeing(
                Collectors.counting(), Collectors.minBy(Comparator.comparing(P::a)), (c, m) -> c + " " + m)));
        print(l.stream().sorted(Comparator.comparing(P::a).thenComparing(P::n, Comparator.reverseOrder()))
                        .map(P::n)
                        .toList());
        print(l.stream().mapToInt(P::a).max() + " " + l.stream().mapToInt(P::a).average() + " "
                + l.stream().mapToLong(P::a).sum() + " " + l.stream().mapToDouble(P::a).sum());
        print(l.stream().map(P::a).reduce(Integer::max) + " " + l.stream().map(P::a).reduce(0, Integer::sum)
                + " " + l.stream().count());
        print(l.stream().max(Comparator.comparingInt(P::a)).get() + " "
                + l.stream().min(Comparator.comparing(P::n)).map(P::n).orElse("-"));
        print(IntStream.rangeClosed(1, 5).boxed().collect(Collectors.toList()) + " "
                + Arrays.toString(IntStream.iterate(1, i -> i < 100, i -> i * 3).toArray()));
        print(Stream.of("a,b", "c")
                        .flatMap(s -> Arrays.stream(s.split(",")))
                        .peek(s -> System.out.print(s + ";"))
                        .skip(1)
                        .limit(1)
                        .findAny());
        print(Stream.of(5, 3, 5, 1).distinct().sorted(Collections.reverseOrder()).toList() + " "
                + Stream.of(1, 2, 3, 4).takeWhile(i -> i < 3).toList()
                + Stream.of(1, 2, 3, 4).dropWhile(i -> i < 3).toList());
        print(DoubleStream.of(1.5, 2.5).map(d -> d * 2).boxed().toList() + " "
                + LongStream.range(0, 4).mapToObj(Long::toString).collect(Collectors.joining()));
        print(Stream.of(1, 2, 3)
                        .<String>mapMulti((i, c) -> {
                            for (int k = 0; k < i; k++) c.accept(i + "");
                        })
                        .toList());
        print(Stream.concat(Stream.of(1), Stream.of(2)).noneMatch(i -> i > 5) + " "
                + Stream.of(1, 2).anyMatch(i -> i > 1) + " " + IntStream.range(0, 3).allMatch(i -> i < 3));
        print(Arrays.stream(new int[] {4, 5, 6}, 1, 3).sum() + " "
                + Arrays.stream(new double[] {1, 2}).average() + " "
                + Arrays.stream(new String[] {"z", "y"}).sorted().toList());
        print(IntStream.range(0, 1000).parallel().filter(i -> i % 7 == 0).sum() + " "
                + l.parallelStream().map(P::n).collect(Collectors.toList()));
        print(Stream.of("x", "y").collect(Collectors.toUnmodifiableSet()).size() + " "
                + Stream.of("b", "a").collect(Collectors.toCollection(TreeSet::new)));
        print(new TreeMap<>(Map.of("k", 1, "j", 2))
                        .entrySet()
                        .stream()
                        .map(e -> e.getKey() + e.getValue())
                        .toList());
        Stream<Integer> s = Stream.of(1);
        s.toList();
        attempt(() -> s.toList());
        try (Stream<String> c = Stream.of("q").onClose(() -> print("closed"))) {
            print(c.toList());
        }
        Iterator<Integer> it = Stream.iterate(1, i -> i + 1).iterator();
        it.next();
        print(it.next());
        Object[] o = Stream.of(1, 2).toArray();
        Integer[] in = Stream.of(1, 2).toArray(Integer[] ::new);
        print(o.length + in.length);
        attempt(() -> Stream.of(1, null).toList());
        attempt(() -> {
            Stream.of("a")
                    .map(x -> {
                        if (true)
                            throw new IllegalStateException("boom");
                        return x;
                    })
                    .toList();
            return 1;
        });
        print(Stream.generate(() -> "g").limit(3).toList() + " "
                + Stream.<String>builder().add("1").add("2").build().toList()
                + Stream.ofNullable(null).count());
        print(l.stream().collect(Collectors.filtering(x -> x.a() == 20, Collectors.toList())) + " "
                + l.stream().collect(Collectors.reducing(0, P::a, Integer::sum)) + " "
                + l.stream().map(P::n).collect(
                        Collectors.collectingAndThen(Collectors.toList(), List::size)));
        print(Collections.unmodifiableList(l).stream().count() + " " + Optional.of(3).stream().toList() + " "
                + new BitSet().stream().count() + " "
                + IntStream.of(3, 1, 2).sorted().mapToObj(Integer::toString).toList());
        print(Stream.of(1, 2, 3).toString().startsWith("java.util.stream.ReferencePipeline$Head@") + " "
                + l.stream().getClass());
    }
}
