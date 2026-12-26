import java.math.*;
import java.util.*;
import java.util.concurrent.*;
import java.util.random.*;
import java.util.stream.*;

/** Random numbers with a seed, and the collections that were missing with them. */
public class RandomNumbers {
    static void print(Object o) {
        System.out.println(o);
    }

    enum E { A, B, C }

    interface Step {
        void run() throws Exception;
    }

    static void attempt(Step step) {
        try {
            step.run();
        } catch (Exception e) {
            print(e);
        }
    }

    public static void main(String[] a) throws Exception {
        Random r = new Random(42);
        print(r.nextInt() + " " + r.nextInt(100) + " " + r.nextInt(5, 10) + " " + r.nextLong() + " "
                + r.nextLong(50) + " " + r.nextDouble() + " " + r.nextFloat() + " " + r.nextGaussian() + " "
                + r.nextBoolean() + " " + r.nextDouble(3) + " " + r.nextInt(64));
        byte[] b = new byte[7];
        r.nextBytes(b);
        print(Arrays.toString(b));
        print(r.ints(5).boxed().toList() + " " + r.ints(5, 0, 10).boxed().toList() + " "
                + r.longs(2).boxed().toList() + " " + r.doubles(2).boxed().toList() + " "
                + r.ints(0, 3).limit(6).boxed().toList());
        print(r.nextExponential());
        attempt(() -> r.nextInt(0));
        List<Integer> l = new ArrayList<>(IntStream.range(0, 20).boxed().toList());
        Collections.shuffle(l, new Random(7));
        print(l);
        Collections.shuffle(l);
        print(l.stream().mapToInt(x -> x).sum());
        SplittableRandom s = new SplittableRandom(9);
        print(s.nextInt() + " " + s.nextInt(10) + " " + s.split().nextLong() + " "
                + s.ints(3).boxed().toList());
        new SplittableRandom().nextInt();
        Random sub = new Random(1) {
            protected int next(int bits) {
                return 3;
            }
        };
        print(sub.nextInt() + " " + sub.nextInt(8) + " " + sub.nextLong());
        ThreadLocalRandom t = ThreadLocalRandom.current();
        boolean ok = true;
        for (int i = 0; i < 1000; i++) {
            int x = t.nextInt(3, 9);
            ok &= x >= 3 && x < 9;
            long y = t.nextLong(7);
            ok &= y >= 0 && y < 7;
            double z = t.nextDouble();
            ok &= z >= 0 && z < 1;
        }
        print(ok + " " + (t == ThreadLocalRandom.current()) + " " + t.ints(4, 0, 2).allMatch(x -> x < 2));
        attempt(() -> t.setSeed(1));
        print(new BigInteger(100, new Random(3)) + " " + BigInteger.probablePrime(64, new Random(3)) + " "
                + new BigInteger("1000000007").isProbablePrime(20) + " "
                + new BigInteger("1000000008").nextProbablePrime());
        PriorityQueue<String> q = new PriorityQueue<>(Comparator.reverseOrder());
        q.addAll(List.of("b", "z", "a", "m"));
        print(q + " " + q.poll() + q.peek() + q.size() + q.remove("a") + q);
        print(q.stream().sorted().toList());
        Deque<Integer> d = new ArrayDeque<>(List.of(1, 2, 3));
        print(d.reversed() + " " + new ArrayList<>(List.of(1, 2, 3)).reversed() + " "
                + new LinkedHashSet<>(List.of(4, 5)).reversed() + " "
                + new TreeSet<>(List.of(4, 5)).reversed() + " "
                + new LinkedList<>(List.of(6, 7)).reversed().getFirst());
        LinkedHashMap<String, Integer> m = new LinkedHashMap<>();
        m.put("x", 1);
        m.put("y", 2);
        print(m.firstEntry() + " " + m.lastEntry() + " " + m.reversed() + " " + m.pollFirstEntry() + m
                + m.sequencedKeySet().reversed() + m.sequencedValues() + m.sequencedEntrySet().getLast());
        TreeMap<String, Integer> tm = new TreeMap<>(Map.of("k", 1, "j", 2));
        print(tm.reversed() + " " + tm.sequencedKeySet().getFirst() + tm.pollLastEntry());
        int[] big = new Random(1).ints(30000).toArray();
        int[] c = big.clone();
        Arrays.parallelSort(c);
        Arrays.sort(big);
        print(Arrays.equals(big, c) + " " + Arrays.hashCode(c));
        long[] lg = new Random(2).longs(5000).toArray();
        Arrays.parallelSort(lg);
        double[] db = new Random(2).doubles(5000).toArray();
        Arrays.sort(db);
        print(Arrays.hashCode(lg) + " " + Arrays.hashCode(db));
        int[] px = {1, 2, 3, 4};
        Arrays.parallelPrefix(px, Integer::sum);
        print(Arrays.toString(px));
        Integer[] ib = {3, 1, 2};
        Arrays.parallelSort(ib);
        Arrays.setAll(px, i -> i * i);
        print(Arrays.toString(ib) + Arrays.toString(px)
                + Arrays.compareUnsigned(new byte[] {1}, new byte[] {-1}));
        EnumMap<E, Integer> em = new EnumMap<>(E.class);
        em.put(E.B, 2);
        print(em + " " + (em.hashCode() == new EnumMap<>(em).hashCode()) + " "
                + EnumSet.allOf(E.class).stream().map(E::name).toList() + " "
                + Arrays.stream(E.values()).toList() + " " + (E.A.hashCode() == E.A.hashCode()));
        BitSet bs = new BitSet();
        bs.set(1);
        bs.set(5);
        print(bs.stream().boxed().toList());
        print(TimeUnit.SECONDS.toMillis(2) + " " + Collections.max(List.of(1, 3, 2))
                + Collections.nCopies(2, "x"));
    }
}
