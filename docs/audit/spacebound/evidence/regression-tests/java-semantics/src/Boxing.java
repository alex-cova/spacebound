// Boxing: valueOf caches (Integer/Short/Long/Byte/Character -128..127 or 0..127,
// Boolean), new instances outside the cache, == vs equals across box types, unboxing
// NPE, autoboxing in collections (remove(int) vs remove(Object)), compound ops on boxes,
// box equality with mixed types, and caching through autoboxing in loops.
import java.util.*;

public class Boxing {
    static volatile int VI;
    static int ri(int x) { VI = x; return VI; }
    static void p(String k, Object v) { System.out.println(k + " = " + v); }

    @SuppressWarnings({"removal", "deprecation"})
    public static void main(String[] args) {
        Integer a = 127, b = 127, c = 128, d = 128;
        p("Integer cache", (a == b) + " " + (c == d) + " " + c.equals(d));
        Integer m1 = ri(-128), m2 = ri(-128), m3 = ri(-129), m4 = ri(-129);
        p("Integer cache low", (m1 == m2) + " " + (m3 == m4));
        p("Integer.valueOf", (Integer.valueOf(ri(100)) == Integer.valueOf(ri(100))) + " " + (Integer.valueOf(ri(1000)) == Integer.valueOf(ri(1000))));
        p("new Integer", (new Integer(5) == new Integer(5)) + " " + (new Integer(5) == Integer.valueOf(5)) + " " + new Integer(5).equals(5));
        Long l1 = 127L, l2 = 127L, l3 = 128L, l4 = 128L;
        p("Long cache", (l1 == l2) + " " + (l3 == l4) + " " + (Long.valueOf(-128) == Long.valueOf(-128)) + " " + (Long.valueOf(-129) == Long.valueOf(-129)));
        Short s1 = 127, s2 = 127, s3 = 128, s4 = 128;
        p("Short cache", (s1 == s2) + " " + (s3 == s4));
        Byte b1 = (byte) ri(-128), b2 = (byte) ri(-128), b3 = (byte) ri(127), b4 = (byte) ri(127);
        p("Byte all cached", (b1 == b2) + " " + (b3 == b4));
        Character c1 = 'a', c2 = 'a', c3 = (char) ri(128), c4 = (char) ri(128), c5 = (char) ri(127), c6 = (char) ri(127);
        p("Character cache", (c1 == c2) + " " + (c3 == c4) + " " + (c5 == c6));
        Boolean t1 = true, t2 = Boolean.valueOf("TRUE"), t3 = Boolean.parseBoolean("yes");
        p("Boolean", (t1 == t2) + " " + (t1 == Boolean.TRUE) + " " + t3 + " " + (new Boolean(true) == Boolean.TRUE) + " " + Boolean.logicalXor(true, false));
        Double d1 = 1.0, d2 = 1.0;
        Float f1 = 1.0f, f2 = 1.0f;
        p("Double/Float not cached", (d1 == d2) + " " + (f1 == f2) + " " + d1.equals(d2));
        Integer i1 = 10;
        Long ll = 10L;
        p("cross type equals", i1.equals(ll) + " " + ll.equals(10) + " " + ll.equals(10L) + " " + (i1.longValue() == ll) + " " + new Short((short) 10).equals(10) + " " + Objects.equals(i1, 10));
        p("== mixed unboxes", (i1 == 10) + " " + (ll == 10) + " " + (i1 == 10L) + " " + (c == 128));
        Integer big1 = 1000, big2 = 1000;
        p("relational unboxes", (big1 <= big2 && big1 >= big2) + " " + (big1 == big2));
        Integer n = null;
        try { int x = n; p("unbox null", x); } catch (NullPointerException e) { p("unbox null", "NPE"); }
        try { if (n == 0) p("cmp", "?"); } catch (NullPointerException e) { p("compare null to 0", "NPE"); }
        try { Long nl = null; long y = nl + 1; p("arith null", y); } catch (NullPointerException e) { p("arith null", "NPE"); }
        Boolean nb = null;
        try { if (nb) p("if null boolean", "?"); } catch (NullPointerException e) { p("if null Boolean", "NPE"); }
        Integer counter = 0;
        for (int i = 0; i < 300; i++) counter++;
        p("boxed ++", counter + " " + (counter == 300));
        Integer before = 127;
        Integer after = before;
        after++;
        p("boxed ++ new object", before + " " + after + " " + (before == after));
        Integer x5 = 5;
        x5 += 1000;
        x5 *= 2;
        x5 >>= 1;
        p("boxed compound", x5);
        Character ch = 'a';
        ch++;
        p("Character ++", ch);
        Double dd = 0.1;
        dd += 0.2;
        p("Double +=", dd);
        List<Integer> list = new ArrayList<>(List.of(10, 20, 30, 1, 2));
        list.remove(1);
        p("remove(int index)", list);
        list.remove(Integer.valueOf(1));
        p("remove(Object)", list);
        Set<Short> shorts = new HashSet<>();
        for (short i = 0; i < 5; i++) { shorts.add(i); shorts.remove(i - 1); }
        p("short set puzzle", shorts.size());
        Map<Long, String> map = new HashMap<>();
        map.put(1L, "one");
        p("map Long key with int", map.get(1) + " " + map.get(1L) + " " + map.containsKey((long) 1));
        List<Object> mixed = new ArrayList<>();
        mixed.add(1); mixed.add(1L); mixed.add(1.0); mixed.add('1'); mixed.add((byte) 1); mixed.add((short) 1); mixed.add(true); mixed.add(1.0f);
        StringBuilder sb = new StringBuilder();
        for (Object o : mixed) sb.append(o.getClass().getSimpleName()).append('=').append(o).append(' ');
        p("autobox types", sb);
        p("contains", mixed.contains(1) + " " + mixed.contains((short) 1) + " " + mixed.contains(2) + " " + mixed.indexOf(1.0));
        Integer[] arr = {3, 1, 2};
        Arrays.sort(arr);
        int total = 0;
        for (int v : arr) total += v;
        p("unbox in foreach", total + " " + Arrays.toString(arr));
        Object o = 42;
        p("Object holding Integer", (o instanceof Integer) + " " + (o instanceof Number) + " " + (o instanceof Comparable) + " " + o.getClass().getName());
        Number num = 3.75;
        p("Number conversions", num.intValue() + " " + num.longValue() + " " + num.floatValue() + " " + num.byteValue() + " " + Integer.valueOf(300).byteValue() + " " + Double.valueOf(-1.9).shortValue());
        p("compareTo", Integer.valueOf(5).compareTo(7) + " " + Double.valueOf(Double.NaN).compareTo(1.0) + " " + Boolean.TRUE.compareTo(false) + " " + Character.valueOf('b').compareTo('a'));
        p("toString/hash", Integer.valueOf(-7).hashCode() + " " + Long.valueOf(1L << 32).hashCode() + " " + Double.valueOf(0.5).hashCode() + " " + Character.valueOf('z').hashCode() + " " + Boolean.FALSE.hashCode() + " " + Float.valueOf(2.5f).hashCode());
        p("MIN/MAX boxes", Integer.valueOf(Integer.MIN_VALUE) + " " + Long.valueOf(Long.MAX_VALUE) + " " + Short.valueOf(Short.MIN_VALUE) + " " + Byte.valueOf(Byte.MAX_VALUE) + " " + (int) Character.valueOf(Character.MAX_VALUE));
        long sum = 0L;
        Long boxedSum = 0L;
        for (int i = 0; i < 1000; i++) { sum += i; boxedSum += i; }
        p("boxed loop", sum + " " + boxedSum + " " + boxedSum.equals(sum));
        p("ternary unboxing NPE", ternaryNpe());
        p("Integer.getInteger", Integer.getInteger("no.such.property", 77));
        Integer fromString = Integer.valueOf("127");
        p("valueOf(String) cached", (fromString == Integer.valueOf(127)) + " " + (Integer.valueOf("128") == Integer.valueOf(128)));
    }
    static String ternaryNpe() {
        Integer nothing = null;
        try {
            Integer r = ri(1) == 1 ? nothing : Integer.valueOf(0);
            Integer r2 = ri(1) == 1 ? nothing : 0;
            return "r=" + r + " r2=" + r2;
        } catch (NullPointerException e) {
            return "NPE";
        }
    }
}
