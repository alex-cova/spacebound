import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collection;
import java.util.Collections;
import java.util.ConcurrentModificationException;
import java.util.Enumeration;
import java.util.HashMap;
import java.util.Hashtable;
import java.util.IdentityHashMap;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.LinkedList;
import java.util.List;
import java.util.Map;
import java.util.NavigableMap;
import java.util.Set;
import java.util.SortedMap;
import java.util.TreeMap;
import java.util.TreeSet;

/** Views, wrappers and sorted collections compiled from the JDK. */
public class CollectionViews {
    static void maps() {
        for (Map<String, Integer> map : List.of(
                new HashMap<String, Integer>(), new LinkedHashMap<String, Integer>(),
                new TreeMap<String, Integer>(), new Hashtable<String, Integer>())) {
            map.put("b", 2);
            map.put("a", 1);
            map.put("c", 3);
            int sum = 0;
            for (int value : map.values()) sum += value;
            List<String> keys = new ArrayList<>(map.keySet());
            Collections.sort(keys);
            System.out.println(sum + " " + keys + " " + map.values().contains(3) + " " + map.entrySet().size());
            map.keySet().remove("a");
            map.values().remove(3);
            System.out.println(map);
            map.entrySet().clear();
            System.out.println(map.isEmpty());
        }
        Map<Object, String> identity = new IdentityHashMap<>();
        String key = "key";
        identity.put(key, "one");
        System.out.println(identity.keySet().contains(key) + " " + identity.values() + " " + identity.entrySet());
    }

    static void trees() {
        NavigableMap<Integer, String> tree = new TreeMap<>();
        for (int i = 0; i < 200; i++) tree.put(i * 37 % 200, "v" + i);
        for (int i = 0; i < 200; i += 3) tree.remove(i);
        System.out.println(tree.size() + " " + tree.firstKey() + " " + tree.lastEntry());
        System.out.println(tree.floorKey(99) + " " + tree.ceilingKey(99) + " " + tree.higherKey(199));
        SortedMap<Integer, String> middle = tree.subMap(50, 60);
        System.out.println(middle);
        System.out.println(tree.descendingMap().firstKey() + " " + tree.headMap(5) + " " + tree.tailMap(196, false));
        TreeSet<String> words = new TreeSet<>((a, b) -> b.compareTo(a));
        words.addAll(List.of("pear", "fig", "apple", "fig"));
        System.out.println(words + " " + words.first() + " " + words.descendingSet());
        try {
            new TreeMap<String, String>().put(null, "x");
        } catch (NullPointerException e) {
            System.out.println("null key");
        }
    }

    static void lists() {
        List<String> list = new ArrayList<>(List.of("a", "b", "c", "d"));
        List<String> middle = list.subList(1, 3);
        middle.set(0, "B");
        middle.add("x");
        System.out.println(list + " " + middle + " " + middle.indexOf("x"));
        list.add("late");
        try {
            System.out.println(middle.size());
        } catch (ConcurrentModificationException e) {
            System.out.println("stale view");
        }
        LinkedList<String> linked = new LinkedList<>(list);
        linked.addFirst("first");
        linked.removeLast();
        linked.add(2, "two");
        System.out.println(linked + " " + linked.peekLast() + " " + linked.indexOf("two"));
        List<Integer> fixed = Arrays.asList(3, 1, 2);
        Collections.sort(fixed);
        System.out.println(fixed);
        try {
            fixed.add(4);
        } catch (UnsupportedOperationException e) {
            System.out.println("fixed size");
        }
        System.out.println(List.of(1, 2, 3, 4).subList(1, 3));
    }

    static void wrappers() {
        List<String> synced = Collections.synchronizedList(new ArrayList<>());
        synced.add("s");
        Set<String> set = Collections.synchronizedSet(new TreeSet<>(List.of("z", "y")));
        System.out.println(synced + " " + set);
        System.out.println(Collections.singleton("one") + " " + Collections.singletonList("two")
            + " " + Collections.singletonMap("k", "v") + " " + Collections.nCopies(3, "n"));
        Collection<String> locked = Collections.unmodifiableCollection(synced);
        try {
            locked.clear();
        } catch (UnsupportedOperationException e) {
            System.out.println("read only " + locked);
        }
        Set<String> fromMap = Collections.newSetFromMap(new LinkedHashMap<>());
        fromMap.add("m");
        fromMap.add("m");
        System.out.println(fromMap);
        List<Integer> numbers = new ArrayList<>(List.of(2, 3, 1));
        numbers.sort(Collections.reverseOrder());
        System.out.println(numbers);
        Enumeration<Integer> each = Collections.enumeration(numbers);
        while (each.hasMoreElements()) System.out.print(each.nextElement() + ";");
        System.out.println();
        Iterator<Object> none = Collections.emptyIterator();
        System.out.println(none.hasNext() + " " + Collections.emptyMap() + Collections.emptySet());
    }

    public static void main(String[] args) {
        maps();
        trees();
        lists();
        wrappers();
    }
}
