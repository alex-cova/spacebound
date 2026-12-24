import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collection;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Optional;
import java.util.Set;
import java.util.stream.Collector;
import java.util.stream.Collectors;
import java.util.stream.Stream;

/** Results of every supported source, operation, and collector. */
public class StreamOps {
    static List<String> words() {
        List<String> list = new ArrayList<>();
        for (String s : new String[] {"pear", "fig", "apple", "fig", "kiwi", "date", "apple"}) {
            list.add(s);
        }
        return list;
    }

    static void sources() {
        System.out.println("list " + words().stream().toList());
        System.out.println("list.of " + List.of("a", "b", "c").stream().toList());
        System.out.println("empty list " + new ArrayList<String>().stream().toList());
        System.out.println("emptyList() " + Collections.<String>emptyList().stream().toList());
        Collection<String> collection = words();
        System.out.println("collection " + collection.stream().toList().size());
        Set<String> set = new HashSet<>(words());
        System.out.println("set " + set.stream().toList());
        System.out.println("of one " + Stream.of("solo").toList());
        System.out.println("of many " + Stream.of("x", "y", "z").toList());
        System.out.println("of null " + Stream.of((String) null).toList());
        System.out.println("empty " + Stream.empty().toList());
        System.out.println("array " + Arrays.stream(new String[] {"1", "2"}).toList());
        System.out.println("empty array " + Arrays.stream(new String[0]).toList());
    }

    static void operations() {
        System.out.println("filter " + words().stream().filter(s -> s.length() == 4).toList());
        System.out.println("map " + words().stream().map(s -> s.length()).toList());
        System.out.println("skip " + words().stream().skip(5).toList());
        System.out.println("skip none " + words().stream().skip(0).toList().size());
        System.out.println("skip all " + words().stream().skip(99).toList());
        System.out.println("distinct " + words().stream().distinct().toList());
        System.out.println("sorted " + words().stream().sorted((a, b) -> a.compareTo(b)).toList());
        System.out.println("sorted stable "
            + words().stream().sorted((a, b) -> a.length() - b.length()).toList());
        System.out.println("flatMap " + Stream.of("ab", "", "cde")
            .flatMap(s -> Arrays.stream(s.split(""))).toList());
        System.out.println("flatMap null " + Stream.of(1, 2, 3)
            .flatMap(i -> i == 2 ? null : Stream.of(i, i * 10)).toList());
        System.out.println("flatMap nested " + Stream.of(1, 2)
            .flatMap(i -> Stream.of(i, i + 5).flatMap(j -> Stream.of(j, -j)).skip(1)).toList());
        System.out.println("chain " + words().stream().filter(s -> s.length() > 3).distinct()
            .sorted((a, b) -> b.compareTo(a)).skip(1).map(s -> s + "!").toList());
        List<Integer> many = new ArrayList<>();
        for (int i = 0; i < 1000; i++) {
            many.add((i * 7919) % 503);
        }
        List<Integer> sorted = many.stream().distinct().sorted((a, b) -> a - b).toList();
        System.out.println("many " + sorted.size() + " " + sorted.get(0) + " " + sorted.get(502));
        Object[] mixed = {1, 1L, 1.0, 1, "1", null, 1L, null, 0.0, -0.0, 'a', 'a', true, true};
        System.out.println("distinct mixed " + Arrays.stream(mixed).distinct().toList());
    }

    static void terminals() {
        System.out.println("any " + words().stream().anyMatch(s -> s.equals("kiwi"))
            + words().stream().anyMatch(s -> s.equals("plum"))
            + new ArrayList<String>().stream().anyMatch(s -> true));
        System.out.println("all " + words().stream().allMatch(s -> s.length() > 2)
            + words().stream().allMatch(s -> s.length() > 3)
            + new ArrayList<String>().stream().allMatch(s -> false));
        Optional<String> first = words().stream().filter(s -> s.length() > 4).findFirst();
        System.out.println("first " + first + " " + first.get() + " " + Stream.empty().findFirst());
        StringBuilder seen = new StringBuilder();
        words().stream().forEach(s -> seen.append(s).append(';'));
        System.out.println("forEach " + seen);
    }

    static void collectors() {
        List<String> list = words().stream().collect(Collectors.toList());
        list.add("more");
        System.out.println("toList " + list + " " + (list instanceof ArrayList));
        Set<String> set = words().stream().collect(Collectors.toSet());
        set.add("fig");
        System.out.println("toSet " + set + " " + set.contains("kiwi") + set.contains("plum"));
        System.out.println("joining " + words().stream().collect(Collectors.joining()));
        System.out.println("joining , " + words().stream().collect(Collectors.joining(", ")));
        System.out.println("joining null " + Stream.of("a", null, "b").collect(Collectors.joining("-")));
        System.out.println("joining empty [" + Stream.<String>empty().collect(Collectors.joining(",")) + "]");
        ArrayList<String> into = words().stream().collect(Collectors.toCollection(() -> new ArrayList<>()));
        System.out.println("toCollection " + into.size() + into);
        Collector<String, StringBuilder, String> finish = Collector.of(
            () -> new StringBuilder("<"), (sb, s) -> sb.append(s.charAt(0)), (a, b) -> a,
            sb -> sb.append(">").toString());
        System.out.println("of " + words().stream().collect(finish)
            + Stream.of("reused").collect(finish));
        Collector<String, List<String>, List<String>> identity = Collector.of(
            () -> new ArrayList<>(), (l, s) -> l.add(s), (a, b) -> a);
        System.out.println("of identity " + words().stream().skip(4).collect(identity));
        Collector<String, List<String>, List<String>> skipped = Collector.of(
            () -> new ArrayList<>(), (l, s) -> l.add(s), (a, b) -> a, l -> null,
            Collector.Characteristics.IDENTITY_FINISH);
        System.out.println("of skipped finisher " + words().stream().skip(5).collect(skipped));
    }

    static void unmodifiable() {
        List<String> list = Stream.of("a", null).toList();
        System.out.println("nulls " + list.contains(null) + list.indexOf("a") + list.get(1));
        try {
            list.add("b");
            System.out.println("added");
        } catch (UnsupportedOperationException e) {
            System.out.println("unmodifiable");
        }
    }

    public static void main(String[] args) {
        sources();
        operations();
        terminals();
        collectors();
        unmodifiable();
    }
}
