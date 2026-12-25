import java.util.ArrayList;
import java.util.List;
import java.util.TreeSet;
import java.util.concurrent.ConcurrentSkipListMap;
import java.util.concurrent.ConcurrentSkipListSet;
import java.util.concurrent.atomic.LongAdder;
import java.util.stream.Collectors;
import java.util.stream.Stream;

/** Sorted collections for several threads, and texts made from them. */
public class SortedMaps {
    public static void main(String[] args) throws Exception {
        ConcurrentSkipListMap<Integer, String> map = new ConcurrentSkipListMap<>();
        LongAdder added = new LongAdder();
        List<Thread> threads = new ArrayList<>();
        for (int t = 0; t < 4; t++) {
            int start = t;
            threads.add(new Thread(() -> {
                for (int i = start; i < 2000; i += 4) {
                    map.put(i, "v" + i);
                    added.increment();
                }
            }));
        }
        for (Thread thread : threads) thread.start();
        for (Thread thread : threads) thread.join();
        added.add(5);
        System.out.println(map.size() + " " + added.sum() + " " + added);
        int expected = 0;
        for (int key : map.keySet()) if (key != expected++) System.out.println("missing " + key);
        map.keySet().removeIf(key -> key > 6);
        System.out.println(map + " " + map.firstKey() + " " + map.floorKey(9) + " " + map.higherEntry(3));
        System.out.println(map.headMap(3) + " " + map.descendingMap().tailMap(2) + " " + map.pollFirstEntry());
        ConcurrentSkipListSet<String> set = new ConcurrentSkipListSet<>(List.of("c", "a", "b"));
        System.out.println(set + " " + set.descendingSet() + " " + set.add("a") + " " + set.ceiling("bb"));

        System.out.println(String.join("-", set) + String.join(",", new TreeSet<>(List.of("q", "p"))) + String.join("+", new ArrayList<>()));
        String listed = Stream.of("a", "b").collect(
            Collectors.collectingAndThen(Collectors.toList(), list -> list.size() + " " + list));
        String joined = Stream.of("a", "b").collect(
            Collectors.collectingAndThen(Collectors.joining("/"), String::toUpperCase));
        System.out.println(listed + " " + joined);
        System.setProperty("some.number", "0x1F");
        System.out.println(Integer.getInteger("some.number") + " " + Integer.getInteger("none") + " " + Integer.getInteger("none", 3));
    }
}
