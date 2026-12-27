import java.util.*;

/** Core collections: List, Set, Map, Deque, Queue, views, sorting, iterators. */
public class CollectionsCore {
    enum Key { A, B, C }

    static <T extends Comparable<T>> T maxOf(Collection<T> c) {
        T best = null;
        for (T t : c) if (best == null || t.compareTo(best) > 0) best = t;
        return best;
    }

    static String sorted(Iterable<Integer> it) {
        List<Integer> l = new ArrayList<>();
        for (int i : it) l.add(i);
        Collections.sort(l);
        return l.toString();
    }

    static void lists() {
        List<String> l = new ArrayList<>(List.of("b", "a", "c"));
        l.add("d");
        l.add(1, "x");
        System.out.println(l + " " + l.remove("x") + " " + l.remove(0) + " " + l.size()
                + " " + l.indexOf("c") + " " + l.contains("a"));
        l.set(0, "B");
        l.sort(Comparator.reverseOrder());
        System.out.println(l + " " + l.subList(1, 3) + " " + l.toArray(new String[0]).length);
        ListIterator<String> li = l.listIterator();
        while (li.hasNext()) {
            String s = li.next();
            if (s.equals("B")) li.set("b");
            else if (s.equals("a")) li.remove();
            else if (s.equals("c")) li.add("C");
        }
        System.out.println(l + " " + li.nextIndex() + " " + li.previousIndex());
        l.removeIf(s -> s.startsWith("C"));
        System.out.println(l + " " + maxOf(l));
        List<Integer> copy = new ArrayList<>(List.of(1, 2, 3));
        copy.replaceAll(x -> x * 10);
        copy.removeIf(x -> x == 20);
        System.out.println(copy + " " + copy.equals(List.of(10, 30)) + " " + copy.hashCode());
        LinkedList<Integer> linked = new LinkedList<>(List.of(1, 2, 3));
        linked.addFirst(0);
        linked.addLast(4);
        System.out.println(linked + " " + linked.pollFirst() + " " + linked.peekLast()
                + " " + linked.removeLast() + " " + linked);
        List<Integer> array = Arrays.asList(4, 1, 3, 2);
        array.sort(null);
        System.out.println(array + " " + List.of(1, 2).equals(List.of(1, 2))
                + " " + List.of().isEmpty() + " " + List.of(1, 2, 3).subList(1, 3));
        System.out.println(Collections.emptyList() + " " + Collections.singletonList("s")
                + " " + Collections.nCopies(3, "n") + " " + Collections.frequency(List.of(1, 2, 1), 1));
        List<Integer> unmod = Collections.unmodifiableList(new ArrayList<>(List.of(1, 2)));
        try {
            unmod.add(3);
        } catch (UnsupportedOperationException e) {
            System.out.println("unmodifiable:" + unmod);
        }
        try {
            l.get(100);
        } catch (IndexOutOfBoundsException e) {
            System.out.println("index:" + e.getClass().getSimpleName());
        }
    }

    static void deques() {
        Deque<Integer> d = new ArrayDeque<>();
        d.addLast(2);
        d.addFirst(1);
        d.push(0);
        d.offerLast(3);
        System.out.println(d + " " + d.peekFirst() + " " + d.peekLast()
                + " " + d.pollFirst() + " " + d.pop() + " " + d);
        Deque<Integer> s = new ArrayDeque<>();
        s.push(1); s.push(2); s.push(3);
        System.out.println(s + " " + s.pop() + " " + s.element() + " " + s.getFirst());
        PriorityQueue<Integer> pq = new PriorityQueue<>(Comparator.reverseOrder());
        pq.addAll(List.of(5, 1, 3, 2));
        StringBuilder order = new StringBuilder();
        while (!pq.isEmpty()) order.append(pq.poll()).append(' ');
        System.out.println(order.toString().trim() + " " + pq.isEmpty());
        PriorityQueue<Integer> natural = new PriorityQueue<>(List.of(5, 1, 3));
        System.out.println(natural.peek() + " " + natural.size());
    }

    static void sets() {
        Set<String> h = new HashSet<>(List.of("a", "b", "a", "c"));
        System.out.println(h.size() + " " + h.contains("b") + " " + h.add("d") + " " + h.add("a"));
        NavigableSet<Integer> t = new TreeSet<>(Comparator.reverseOrder());
        t.addAll(List.of(3, 1, 4, 1, 5));
        System.out.println(t + " " + t.first() + " " + t.last()
                + " " + t.headSet(4) + " " + t.tailSet(3) + " " + t.subSet(5, 1));
        NavigableSet<Integer> nav = new TreeSet<>(List.of(10, 20, 30, 40));
        System.out.println(nav.floor(25) + " " + nav.ceiling(25) + " " + nav.lower(20)
                + " " + nav.higher(40) + " " + nav.descendingSet() + " " + nav.pollFirst() + " " + nav);
        Set<String> linked = new LinkedHashSet<>(List.of("z", "a", "m"));
        linked.remove("a");
        linked.add("b");
        System.out.println(linked);
        Set<Integer> even = new TreeSet<>(List.of(2, 4, 6));
        Set<Integer> small = new TreeSet<>(List.of(1, 2, 3));
        System.out.println(even.containsAll(small) + " " + even.containsAll(List.of(2, 6)));
        Set<Key> keys = EnumSet.allOf(Key.class);
        keys.remove(Key.B);
        System.out.println(keys + " " + EnumSet.noneOf(Key.class) + " " + keys.contains(Key.A));
        BitSet bits = new BitSet();
        bits.set(2); bits.set(5); bits.set(2, 4); bits.flip(0); bits.clear(2);
        System.out.println(bits + " " + bits.cardinality() + " " + bits.nextSetBit(0)
                + " " + bits.length() + " " + bits.intersects(bitsOf(5)));
    }

    static BitSet bitsOf(int... set) {
        BitSet b = new BitSet();
        for (int i : set) b.set(i);
        return b;
    }

    static void maps() {
        Map<String, Integer> m = new HashMap<>();
        m.put("a", 1); m.put("b", 2); m.put("c", 3);
        m.merge("a", 10, Integer::sum);
        m.compute("b", (k, v) -> v == null ? 0 : v * 3);
        m.putIfAbsent("d", 4);
        m.computeIfAbsent("e", k -> k.length());
        System.out.println(m.get("a") + " " + m.get("b") + " " + m.getOrDefault("z", -1)
                + " " + m.remove("c") + " " + m.remove("z", 1) + " " + m.size());
        System.out.println(new TreeMap<>(m) + " " + m.containsKey("e") + " " + m.containsValue(4));
        NavigableMap<String, Integer> sorted = new TreeMap<>(Comparator.reverseOrder());
        sorted.putAll(m);
        System.out.println(sorted + " " + sorted.firstKey() + " " + sorted.lastEntry());
        NavigableMap<Integer, String> nm = new TreeMap<>();
        nm.put(1, "one"); nm.put(3, "three"); nm.put(5, "five");
        System.out.println(nm.floorEntry(2) + " " + nm.ceilingKey(4) + " " + nm.headMap(3, true)
                + " " + nm.descendingMap() + " " + nm.pollLastEntry() + " " + nm);
        LinkedHashMap<String, Integer> lh = new LinkedHashMap<>(16, 0.75f, true);
        lh.put("a", 1); lh.put("b", 2); lh.put("c", 3);
        lh.get("a");
        System.out.println(lh.keySet() + " " + lh.values());
        Map<Key, String> em = new EnumMap<>(Key.class);
        em.put(Key.C, "c"); em.put(Key.A, "a");
        System.out.println(em + " " + em.get(Key.A) + " " + em.containsKey(Key.B));
        Map<String, Integer> entries = new HashMap<>(Map.of("x", 1, "y", 2));
        entries.replaceAll((k, v) -> v + 1);
        entries.replace("x", 2, 99);
        System.out.println(new TreeMap<>(entries) + " " + entries.entrySet().stream()
                .map(e -> e.getKey() + "=" + e.getValue()).sorted().toList());
        Set<String> keySet = entries.keySet();
        keySet.remove("y");
        System.out.println(new TreeMap<>(entries) + " " + entries.remove("z", 0));
        try {
            entries.get(null);
        } catch (NullPointerException e) {
            System.out.println("npe");
        }
        try {
            Map.of("k", null);
        } catch (NullPointerException e) {
            System.out.println("map-of-null");
        }
        System.out.println(Map.of("a", 1, "b", 2).size() + " " + Map.entry("q", 9));
    }

    static void viewsAndOrder() {
        List<Integer> l = new ArrayList<>(List.of(5, 2, 9, 1, 7));
        Collections.sort(l);
        System.out.println(l + " " + Collections.binarySearch(l, 7) + " " + Collections.min(l)
                + " " + Collections.max(l));
        Collections.reverse(l);
        Collections.swap(l, 0, 4);
        System.out.println(l + " " + Collections.disjoint(l, List.of(99)) + " " + l.indexOf(9));
        Collections.rotate(l, 2);
        System.out.println(l);
        Collections.shuffle(l, new Random(42));
        System.out.println(l);
        Collections.sort(l, Comparator.comparingInt(x -> x % 3));
        System.out.println(l);
        Iterator<Integer> it = l.iterator();
        it.next();
        it.remove();
        System.out.println(l);
        List<Integer> synced = Collections.synchronizedList(new ArrayList<>(List.of(3, 1)));
        synced.add(2);
        Collections.sort(synced);
        System.out.println(synced + " " + Collections.unmodifiableSet(new HashSet<>(List.of(1, 2))).size());
        Map<String, Integer> m = new HashMap<>();
        for (int i = 0; i < 20; i++) m.put("k" + i, i);
        m.entrySet().removeIf(e -> e.getValue() % 2 == 1);
        System.out.println(m.size() + " " + new TreeMap<>(m).keySet());
        System.out.println(Collections.newSetFromMap(new IdentityHashMap<>()).size());
        Hashtable<String, Integer> table = new Hashtable<>();
        table.put("a", 1);
        System.out.println(table + " " + new ArrayList<>(table.entrySet()));
        System.out.println(new Stack<Integer>() {{ push(1); push(2); }}.pop());
        System.out.println(new Vector<>(List.of(1, 2)).elementAt(1));
    }

    public static void main(String[] args) {
        lists();
        deques();
        sets();
        maps();
        viewsAndOrder();
    }
}
