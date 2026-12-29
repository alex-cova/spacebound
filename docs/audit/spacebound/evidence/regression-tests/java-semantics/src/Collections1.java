// Core collections with deterministic order: HashMap/HashSet iteration with String and
// Integer keys, LinkedHashMap access order and removeEldestEntry, TreeMap navigation,
// PriorityQueue, ArrayDeque, seeded Random/SplittableRandom and Collections.shuffle,
// subList, iterator remove, fail-fast ConcurrentModificationException, unmodifiable
// and List.of exceptions, BitSet, Collections helpers, and BigInteger/BigDecimal.
import java.math.*;
import java.util.*;
import java.util.stream.*;

public class Collections1 {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    interface Action { Object run() throws Throwable; }
    static void t(String label, Action a) {
        try { p(label, a.run()); } catch (Throwable e) { p(label, e.toString()); }
    }

    public static void main(String[] args) {
        Map<String, Integer> hm = new HashMap<>();
        for (String s : "the quick brown fox jumps over the lazy dog again and again zebra apple Aa BB".split(" ")) hm.merge(s, 1, Integer::sum);
        p("HashMap order", hm);
        Set<Integer> hs = new HashSet<>();
        for (int i = 0; i < 40; i++) hs.add((i * 7919) % 1000 - 300);
        p("HashSet order", hs);
        Map<Integer, String> big = new HashMap<>();
        for (int i = 0; i < 100; i++) big.put(i * 1000003, "v" + i);
        p("HashMap resize order", big.keySet().stream().limit(10).toList());
        LinkedHashMap<String, Integer> lru = new LinkedHashMap<>(16, 0.75f, true) {
            protected boolean removeEldestEntry(Map.Entry<String, Integer> e) { return size() > 3; }
        };
        lru.put("a", 1); lru.put("b", 2); lru.put("c", 3); lru.get("a"); lru.put("d", 4);
        p("LRU", lru);
        TreeMap<String, Integer> tm = new TreeMap<>(hm);
        p("TreeMap", tm.firstKey() + " " + tm.lastKey() + " " + tm.headMap("dog") + " " + tm.ceilingKey("c") + " " + tm.floorEntry("m") + " " + tm.descendingMap().firstKey() + " " + tm.subMap("b", true, "f", false).keySet());
        TreeSet<Integer> ts = new TreeSet<>(hs);
        p("TreeSet", ts.first() + " " + ts.last() + " " + ts.higher(0) + " " + ts.lower(0) + " " + ts.headSet(-250).size() + " " + ts.pollFirst());
        PriorityQueue<Integer> pq = new PriorityQueue<>(Comparator.reverseOrder());
        pq.addAll(List.of(5, 1, 9, 3, 7, 9));
        StringBuilder sb = new StringBuilder();
        while (!pq.isEmpty()) sb.append(pq.poll()).append(' ');
        p("PriorityQueue", sb);
        ArrayDeque<String> dq = new ArrayDeque<>();
        dq.push("a"); dq.offerLast("z"); dq.addFirst("b"); dq.add("y");
        p("ArrayDeque", dq + " " + dq.peekFirst() + " " + dq.pollLast() + " " + dq.pop() + " " + dq);
        Random r = new Random(42);
        p("Random(42)", r.nextInt() + " " + r.nextInt(100) + " " + r.nextLong() + " " + r.nextDouble() + " " + r.nextBoolean() + " " + r.nextFloat() + " " + r.nextGaussian() + " " + r.nextInt(5, 10));
        p("Random ints", Arrays.toString(new Random(7).ints(5, 0, 1000).toArray()));
        SplittableRandom sr = new SplittableRandom(99);
        p("SplittableRandom", sr.nextInt() + " " + sr.nextLong() + " " + sr.split().nextInt(50));
        List<Integer> sh = IntStream.range(0, 20).boxed().collect(Collectors.toList());
        Collections.shuffle(sh, new Random(123));
        p("shuffle", sh);
        List<Integer> nums = new ArrayList<>(IntStream.rangeClosed(1, 10).boxed().toList());
        List<Integer> sub = nums.subList(2, 5);
        sub.set(0, 99);
        sub.remove(1);
        p("subList", nums + " " + sub);
        Iterator<Integer> it = nums.iterator();
        while (it.hasNext()) if (it.next() % 2 == 0) it.remove();
        p("iterator remove", nums);
        t("CME", () -> { for (Integer x : nums) if (x == 5) nums.add(100); return "no CME"; });
        t("CME map", () -> { Map<String, Integer> m = new HashMap<>(Map.of("a", 1, "b", 2)); for (String k : m.keySet()) m.put(k + "x", 0); return "no CME"; });
        t("List.of add", () -> List.of(1).add(2));
        t("List.of set", () -> List.of(1).set(0, 2));
        t("unmodifiable add", () -> Collections.unmodifiableList(new ArrayList<>()).add(1));
        t("Map.of dup key", () -> Map.of("k", 1, "k", 2));
        t("Set.of dup", () -> Set.of(1, 1));
        t("List.of get oob", () -> List.of(1, 2).get(5));
        t("ArrayList get oob", () -> new ArrayList<>(List.of(1)).get(3));
        t("ArrayList add oob", () -> { new ArrayList<Integer>().add(2, 5); return "?"; });
        t("LinkedList get oob", () -> new LinkedList<>(List.of(1)).get(-1));
        t("iterator next on empty", () -> new ArrayList<>().iterator().next());
        t("Deque pop empty", () -> new ArrayDeque<>().pop());
        t("TreeMap firstKey empty", () -> new TreeMap<>().firstKey());
        t("Optional.get empty", () -> Optional.empty().get());
        t("subList bad", () -> List.of(1, 2, 3).subList(2, 1));
        BitSet bs = new BitSet();
        bs.set(1); bs.set(5, 9); bs.clear(6); bs.flip(100);
        p("BitSet", bs + " " + bs.cardinality() + " " + bs.length() + " " + bs.nextSetBit(2) + " " + bs.nextClearBit(5) + " " + Arrays.toString(bs.toLongArray()));
        List<String> words = new ArrayList<>(List.of("delta", "alpha", "charlie", "bravo", "echo", "alpha"));
        Collections.sort(words);
        p("Collections", words + " " + Collections.binarySearch(words, "charlie") + " " + Collections.frequency(words, "alpha") + " " + Collections.max(words) + " " + Collections.nCopies(3, "x") + " " + Collections.disjoint(words, List.of("zulu")));
        Collections.reverse(words); Collections.rotate(words, 2); Collections.swap(words, 0, 1);
        p("reverse/rotate/swap", words);
        p("streams", words.stream().distinct().sorted(Comparator.comparing(String::length).thenComparing(Comparator.naturalOrder())).collect(Collectors.joining(",", "<", ">")) + " " + words.stream().collect(Collectors.groupingBy(String::length, TreeMap::new, Collectors.counting())) + " " + IntStream.range(0, 100).summaryStatistics());
        p("toMap order", words.stream().distinct().collect(Collectors.toMap(w -> w, String::length)));
        BigInteger f = BigInteger.ONE;
        for (int i = 2; i <= 30; i++) f = f.multiply(BigInteger.valueOf(i));
        p("BigInteger", f + " " + f.bitLength() + " " + f.mod(BigInteger.valueOf(1000007)) + " " + f.toString(16) + " " + BigInteger.TWO.pow(100).subtract(BigInteger.ONE).isProbablePrime(20) + " " + new BigInteger("-123456789012345678901234567890").divideAndRemainder(BigInteger.valueOf(97))[1] + " " + BigInteger.valueOf(-17).shiftRight(2) + " " + BigInteger.valueOf(48).gcd(BigInteger.valueOf(180)) + " " + BigInteger.valueOf(3).modPow(BigInteger.valueOf(200), BigInteger.valueOf(1000000007)));
        BigDecimal bd = new BigDecimal("1.10").add(new BigDecimal("2.205"));
        p("BigDecimal", bd + " " + bd.scale() + " " + bd.setScale(2, RoundingMode.HALF_EVEN) + " " + new BigDecimal("10").divide(new BigDecimal("3"), 10, RoundingMode.HALF_UP) + " " + new BigDecimal(0.1) + " " + BigDecimal.valueOf(0.1) + " " + new BigDecimal("1E+3").toPlainString() + " " + new BigDecimal("1.0").equals(new BigDecimal("1.00")) + " " + new BigDecimal("1.0").compareTo(new BigDecimal("1.00")) + " " + new BigDecimal("123.4500").stripTrailingZeros() + " " + new BigDecimal("2").sqrt(new MathContext(20)));
        t("BigDecimal non-terminating", () -> BigDecimal.ONE.divide(BigDecimal.valueOf(3)));
        t("BigInteger divide by zero", () -> BigInteger.ONE.divide(BigInteger.ZERO));
        p("UUID", UUID.nameUUIDFromBytes("spacebound".getBytes()) + " " + UUID.fromString("123e4567-e89b-12d3-a456-426614174000").getMostSignificantBits());
        p("Objects", Objects.hash(1, 2, 3) + " " + Objects.toString(null, "dflt") + " " + Objects.requireNonNullElse(null, "else") + " " + Objects.checkIndex(2, 5) + " " + Objects.compare("a", "b", Comparator.naturalOrder()));
        t("Objects.checkIndex bad", () -> Objects.checkIndex(5, 5));
        Scanner sc = new Scanner("12 apples and 3.5 pears\nsecond line");
        p("Scanner", sc.nextInt() + " " + sc.next() + " " + sc.next() + " " + sc.nextDouble() + " " + sc.next() + " [" + sc.nextLine() + "] [" + sc.nextLine() + "] " + sc.hasNext());
        p("String.chars grouping", "mississippi".chars().boxed().collect(Collectors.groupingBy(c -> (char) (int) c, TreeMap::new, Collectors.counting())));
    }
}
