// Exception class and message of invalid calls into the JDK (strings, builders,
// arrays, collections, parsing, boxing). The runtime replaces many of these methods
// with C code, so both can differ from the JDK's Java code.
import java.util.*;
import java.util.stream.*;

public class JdkExceptions {
    interface Op { Object run() throws Throwable; }
    static void t(String name, Op op) {
        try {
            Object r = op.run();
            System.out.println(name + " = ok " + r);
        } catch (Throwable e) {
            System.out.println(name + " = " + e.getClass().getName() + ": " + e.getMessage());
        }
    }

    public static void main(String[] args) {
        String s = "abc";
        char[] two = new char[2];
        String ns = null;
        t("charAt -1", () -> s.charAt(-1));
        t("charAt 3", () -> s.charAt(3));
        t("codePointAt 3", () -> s.codePointAt(3));
        t("codePointBefore 0", () -> s.codePointBefore(0));
        t("codePointCount", () -> s.codePointCount(2, 1));
        t("offsetByCodePoints", () -> s.offsetByCodePoints(0, 4));
        t("substring -1", () -> s.substring(-1));
        t("substring 4", () -> s.substring(4));
        t("substring 2 1", () -> s.substring(2, 1));
        t("subSequence", () -> s.subSequence(0, 4));
        t("getChars dst", () -> { s.getChars(0, 3, two, 0); return ""; });
        t("getChars src", () -> { s.getChars(2, 5, two, 0); return ""; });
        t("getChars neg", () -> { s.getChars(0, 1, two, -1); return ""; });
        t("toCharArray copyValueOf", () -> String.valueOf(two, 1, 2));
        t("valueOf neg", () -> String.valueOf(two, -1, 1));
        t("copyValueOf", () -> String.copyValueOf(two, 0, 3));
        t("new String chars", () -> new String(two, 2, 1));
        t("new String bytes", () -> new String(new byte[2], 1, 2));
        t("new String codepoints", () -> new String(new int[]{0x110000}, 0, 1));
        t("repeat neg", () -> s.repeat(-1));
        t("indexOf range", () -> s.indexOf('a', 2, 1));
        t("indexOf big", () -> s.indexOf('a', 10));
        t("regionMatches", () -> s.regionMatches(-1, "a", 0, 1));
        t("startsWith offset", () -> s.startsWith("a", 10));
        t("compareTo null", () -> s.compareTo(ns));
        t("equalsIgnoreCase null", () -> s.equalsIgnoreCase(null));
        t("compareToIgnoreCase null", () -> s.compareToIgnoreCase(null));
        t("contains null", () -> s.contains(null));
        t("startsWith null", () -> s.startsWith(null));
        t("endsWith null", () -> s.endsWith(null));
        t("indexOf null", () -> s.indexOf(ns));
        t("replace null", () -> s.replace(null, "x"));
        t("split null", () -> s.split(null));
        t("join null delimiter", () -> String.join(null, "a"));
        t("join null element", () -> String.join(",", "a", null));
        t("concat null", () -> s.concat(null));
        t("valueOf null chars", () -> String.valueOf((char[]) null));
        t("new String null chars", () -> new String((char[]) null));
        t("new String null bytes", () -> new String((byte[]) null));
        t("new String null string", () -> new String(ns));
        t("format null", () -> String.format(null, 1));
        t("getBytes null charset", () -> s.getBytes((java.nio.charset.Charset) null));
        t("intern on null", () -> ns.intern());

        StringBuilder sb = new StringBuilder("abc");
        t("sb.charAt", () -> sb.charAt(3));
        t("sb.setCharAt", () -> { sb.setCharAt(-1, 'x'); return ""; });
        t("sb.deleteCharAt", () -> sb.deleteCharAt(3));
        t("sb.delete", () -> sb.delete(2, 1));
        t("sb.substring", () -> sb.substring(4));
        t("sb.substring2", () -> sb.substring(2, 1));
        t("sb.subSequence", () -> sb.subSequence(-1, 1));
        t("sb.replace", () -> sb.replace(4, 5, "x"));
        t("sb.insert char", () -> sb.insert(4, 'x'));
        t("sb.insert str", () -> sb.insert(-1, "x"));
        t("sb.insert chars", () -> sb.insert(0, two, 1, 2));
        t("sb.append chars range", () -> sb.append(two, 1, 2));
        t("sb.append cs range", () -> sb.append((CharSequence) "xy", 1, 3));
        t("sb.setLength", () -> { sb.setLength(-1); return ""; });
        t("sb.codePointAt", () -> sb.codePointAt(3));
        t("sb.getChars", () -> { sb.getChars(0, 4, new char[10], 0); return ""; });
        t("sb.indexOf null", () -> sb.indexOf(null));
        t("sb.append null chars", () -> sb.append((char[]) null));
        t("sb.insert null chars", () -> sb.insert(0, (char[]) null));
        t("sb.appendCodePoint bad", () -> sb.appendCodePoint(-1));
        t("new sb neg", () -> new StringBuilder(-1));
        t("new sb null", () -> new StringBuilder(ns));
        StringBuffer bf = new StringBuffer("ab");
        t("sbf.charAt", () -> bf.charAt(2));
        t("sbf.insert", () -> bf.insert(3, "x"));
        t("sbf.delete", () -> bf.delete(3, 4));

        t("toChars bad", () -> Character.toChars(0x110000));
        t("toString cp", () -> Character.toString(-5));
        t("codePointAt chars", () -> Character.codePointAt(two, 2));
        t("Character.getName bad", () -> Character.getName(0x110000));
        t("Integer.parseInt radix", () -> Integer.parseInt("1", 40));
        t("Integer.valueOf null", () -> Integer.valueOf((String) null));
        t("Long.parseLong null", () -> Long.parseLong(null));
        t("Double.parseDouble null", () -> Double.parseDouble(null));
        t("Boolean.parseBoolean null", () -> Boolean.parseBoolean(null));
        t("Integer.decode empty", () -> Integer.decode(""));
        t("Short.parseShort range", () -> Short.parseShort("40000"));
        t("Byte.valueOf range", () -> Byte.valueOf("-129"));
        t("Integer.compareTo null", () -> Integer.valueOf(1).compareTo(null));
        t("unbox null", () -> { Integer i = null; return i + 1; });
        t("BigInteger", () -> new java.math.BigInteger("x"));
        t("BigDecimal", () -> new java.math.BigDecimal("1.2.3"));
        t("BigDecimal divide", () -> java.math.BigDecimal.ONE.divide(java.math.BigDecimal.valueOf(3)));

        int[] ia = new int[3];
        t("arraycopy neg", () -> { System.arraycopy(ia, 0, ia, 0, -1); return ""; });
        t("arraycopy bounds", () -> { System.arraycopy(ia, 1, new int[2], 0, 2); return ""; });
        t("arraycopy type", () -> { System.arraycopy(ia, 0, new long[3], 0, 1); return ""; });
        t("arraycopy not array", () -> { System.arraycopy("x", 0, ia, 0, 1); return ""; });
        t("arraycopy store", () -> { System.arraycopy(new Object[]{"a", 1}, 0, new String[2], 0, 2); return ""; });
        t("Arrays.copyOfRange", () -> Arrays.copyOfRange(ia, 4, 5));
        t("Arrays.copyOfRange2", () -> Arrays.copyOfRange(ia, 2, 1));
        t("Arrays.copyOf neg", () -> Arrays.copyOf(ia, -1));
        t("Arrays.fill", () -> { Arrays.fill(ia, 2, 4, 1); return ""; });
        t("Arrays.sort range", () -> { Arrays.sort(ia, 2, 1); return ""; });
        t("Arrays.binarySearch", () -> Arrays.binarySearch(ia, 0, 4, 1));
        t("Arrays.asList set", () -> Arrays.asList(1, 2).add(3));
        t("Arrays.stream", () -> Arrays.stream(ia, 2, 4).sum());
        t("Arrays.hashCode null", () -> Arrays.hashCode((int[]) null));
        t("array clone null", () -> { int[] n = null; return n.clone(); });

        t("list get", () -> new ArrayList<>(List.of(1)).get(1));
        t("list set", () -> new ArrayList<>(List.of(1)).set(-1, 2));
        t("list add at", () -> { new ArrayList<Integer>().add(1, 2); return ""; });
        t("linked get", () -> new LinkedList<>(List.of(1)).get(5));
        t("List.of get", () -> List.of(1, 2).get(2));
        t("List.of add", () -> List.of().add(1));
        t("List.of null", () -> List.of((Object) null));
        t("Map.of dup", () -> Map.of("a", 1, "a", 2));
        t("iterator next", () -> new ArrayList<>().iterator().next());
        t("hashset iterator", () -> new HashSet<>().iterator().next());
        t("Vector get", () -> new Vector<>().get(0));
        t("Stack pop", () -> new Stack<>().pop());
        t("ArrayDeque pop", () -> new ArrayDeque<>().pop());
        t("ArrayDeque add null", () -> new ArrayDeque<>().add(null));
        t("PriorityQueue add", () -> new PriorityQueue<>().add(null));
        t("TreeMap first", () -> new TreeMap<>().firstKey());
        t("Scanner", () -> new Scanner("x").nextInt());
        t("Optional get", () -> Optional.empty().get());
        t("Optional orElseThrow", () -> Optional.empty().orElseThrow());
        t("Objects.checkIndex", () -> Objects.checkIndex(5, 5));
        t("Objects.checkFromToIndex", () -> Objects.checkFromToIndex(2, 1, 5));
        t("Objects.checkFromIndexSize", () -> Objects.checkFromIndexSize(4, 2, 5));
        t("Objects.requireNonNull msg", () -> Objects.requireNonNull(null, "custom"));
        t("Objects.requireNonNull", () -> Objects.requireNonNull(null));
        t("stream reuse", () -> { Stream<Integer> st = Stream.of(1); st.count(); return st.count(); });
        t("IntStream.range toMap", () -> IntStream.range(0, 2).boxed().collect(Collectors.toMap(i -> 0, i -> i)));
        t("Enum valueOf", () -> Thread.State.valueOf("NOPE"));
        t("Class.forName null", () -> Class.forName((String) null));
        t("System.getProperty empty", () -> System.getProperty(""));
        t("Thread.sleep neg", () -> { Thread.sleep(-1); return ""; });
        t("wait neg", () -> { Object o = new Object(); synchronized (o) { o.wait(-1); } return ""; });
        t("Random bound", () -> new Random(1).nextInt(0));
        t("StackTrace setter null", () -> { new Exception().setStackTrace(null); return ""; });
    }
}
