import java.lang.reflect.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.function.*;

/** Core java.lang: Object, String, boxes, Math, Character, Class, enums, records, exceptions. */
public class LangCore {
    record Point(int x, int y) implements Comparable<Point> {
        Point {
            if (x < -100 || y < -100) throw new IllegalArgumentException("out of range");
        }
        public int compareTo(Point o) {
            int c = Integer.compare(x, o.x);
            return c != 0 ? c : Integer.compare(y, o.y);
        }
    }

    enum Color { RED, GREEN, BLUE }

    sealed interface Shape permits Circle, Square { double area(); }
    record Circle(double r) implements Shape { public double area() { return Math.PI * r * r; } }
    record Square(double s) implements Shape { public double area() { return s * s; } }

    static String describe(Object o) {
        if (o instanceof String s && s.length() > 2) return "long-string:" + s.length();
        if (o instanceof Integer i && i > 0) return "positive:" + i;
        return "other:" + o;
    }

    static class Base {
        private final int n;
        Base(int n) { this.n = n; }
        int n() { return n; }
        @Override public boolean equals(Object o) { return o instanceof Base b && b.n == n; }
        @Override public int hashCode() { return Integer.hashCode(n); }
        @Override public String toString() { return "Base(" + n + ")"; }
    }

    static void strings() {
        String s = "  Hello, World  ";
        System.out.println(s.length() + " " + s.strip() + "|" + s.trim() + "|");
        String t = "abcabcabc";
        System.out.println(t.indexOf("bc") + " " + t.lastIndexOf("bc") + " " + t.indexOf('z')
                + " " + t.contains("cab") + " " + t.startsWith("ab") + " " + t.endsWith("bc"));
        System.out.println(t.substring(2, 7) + " " + t.subSequence(1, 5) + " " + t.charAt(4));
        System.out.println(t.replace('a', 'X') + " " + t.replace("bc", "-") + " " + t.replaceAll("[ab]", "."));
        System.out.println(Arrays.toString(" a , b ,, c ".split(",")) + " " + Arrays.toString("a1b22c".split("\\d+")));
        System.out.println(String.join("-", "x", "y", "z") + " " + String.join(",", List.of("p", "q")));
        System.out.println("AbC".equalsIgnoreCase("aBc") + " " + "AbC".compareTo("Abd")
                + " " + "abc".compareToIgnoreCase("ABD"));
        System.out.println("abc".toUpperCase(Locale.ROOT) + " " + "ABC".toLowerCase(Locale.ROOT));
        System.out.println("  x y  ".isBlank() + " " + " \t\n".isBlank() + " " + "ab".repeat(3));
        System.out.println("a\nb\r\nc".lines().toList());
        System.out.println("abc".chars().sum() + " " + "abc".codePoints().count()
                + " " + "abc".codePointAt(1) + " " + Character.toChars(65)[0]);
        System.out.println(new String("héllo".getBytes(StandardCharsets.UTF_8), StandardCharsets.UTF_8));
        System.out.println(String.format(Locale.US, "%d %s %.2f %x %c %b", 42, "hi", 3.14159, 255, 'Z', true));
        System.out.println("x".formatted() + " " + "%s-%d".formatted("a", 7));
        System.out.println("abc".intern() == "abc");
        char[] chars = "xyz".toCharArray();
        System.out.println(new String(chars, 1, 2) + " " + String.valueOf(12) + " " + String.valueOf(true));
        System.out.println("abcdef".stripLeading().substring(2) + " " + "abc".indent(2).replace("\n", "|"));
        System.out.println("a,b,".split(",", -1).length + " " + "a,b,".split(",").length);
        System.out.println(String.CASE_INSENSITIVE_ORDER.compare("a", "B"));
    }

    static void builders() {
        StringBuilder b = new StringBuilder("start");
        b.append(' ').append(12).append(3.5).append(true).append((CharSequence) "seq").append((Object) null);
        b.insert(0, ">").insert(b.length(), "<");
        b.replace(1, 6, "STR").delete(3, 5).reverse();
        System.out.println(b + " " + b.length() + " " + b.charAt(0));
        StringBuffer f = new StringBuffer();
        f.append("a").append(1).insert(1, "-");
        f.setCharAt(0, 'A');
        f.reverse();
        System.out.println(f + " " + f.indexOf("-") + " " + f.substring(0, 1));
        System.out.println(new StringBuilder().appendCodePoint(0x1F600).length());
    }

    static void boxes() {
        System.out.println(Integer.parseInt("-123") + " " + Integer.parseInt("ff", 16)
                + " " + Integer.toHexString(-1) + " " + Integer.toBinaryString(10) + " " + Integer.toOctalString(9));
        System.out.println(Integer.compare(3, 4) + " " + Integer.compareUnsigned(-1, 1)
                + " " + Integer.sum(3, 5) + " " + Integer.max(2, 9) + " " + Integer.hashCode(7));
        System.out.println(Integer.valueOf(12).equals(12) + " " + Integer.valueOf("+10")
                + " " + Integer.toUnsignedString(-1) + " " + Integer.bitCount(255));
        System.out.println(Long.parseLong("-9000000000") + " " + Long.toHexString(255L)
                + " " + Long.compareUnsigned(-1L, 1L) + " " + Long.bitCount(-1L));
        System.out.println(Short.parseShort("-12") + " " + Byte.parseByte("-128") + " " + Byte.toUnsignedInt((byte) -1));
        System.out.println(Double.parseDouble("3.25") + " " + Double.toString(1.0 / 3)
                + " " + Double.isNaN(Double.NaN) + " " + Double.compare(Double.NaN, Double.NaN)
                + " " + (0.0 == -0.0) + " " + Double.doubleToLongBits(-0.0));
        System.out.println(Float.toString(1.5f) + " " + Float.intBitsToFloat(Float.floatToIntBits(2.5f)));
        System.out.println(Boolean.parseBoolean("TRUE") + " " + Boolean.logicalXor(true, true));
        System.out.println(Character.isLetter('é') + " " + Character.isDigit('7')
                + " " + Character.isWhitespace('\t') + " " + Character.toUpperCase('q')
                + " " + Character.getNumericValue('f') + " " + Character.isSurrogate('\uD800'));
        System.out.println(Integer.TYPE + " " + Integer.class + " " + int[].class);
        System.out.println(Integer.valueOf(100) == Integer.valueOf(100));
        System.out.println(Integer.valueOf(1000) == Integer.valueOf(1000));
    }

    static void math() {
        System.out.println(Math.abs(-5) + " " + Math.abs(Integer.MIN_VALUE) + " " + Math.abs(-5L) + " " + Math.abs(-2.5));
        System.out.println(Math.min(3, 5) + " " + Math.max(2.5, 7.5) + " " + Math.floor(-1.5)
                + " " + Math.ceil(-1.5) + " " + Math.round(-1.5) + " " + Math.rint(2.5));
        System.out.println(Math.sqrt(2) + " " + Math.pow(2, 10) + " " + Math.hypot(3, 4)
                + " " + Math.IEEEremainder(5, 3) + " " + Math.copySign(3, -0.0));
        System.out.println(Math.floorDiv(-7, 3) + " " + Math.floorMod(-7, 3)
                + " " + Math.multiplyHigh(1L << 40, 3) + " " + (1L << 63 > 0));
        try {
            Math.addExact(Integer.MAX_VALUE, 1);
        } catch (ArithmeticException e) {
            System.out.println("addExact:" + e.getMessage());
        }
        try {
            Math.toIntExact(Long.MAX_VALUE);
        } catch (ArithmeticException e) {
            System.out.println("toIntExact:" + e.getMessage());
        }
        System.out.println(StrictMath.sin(0) + " " + StrictMath.log(1) + " " + StrictMath.exp(0));
    }

    static void arraysAndObjects() throws Exception {
        int[] a = {5, 1, 4, 2, 3};
        Arrays.sort(a, 1, 4);
        System.out.println(Arrays.toString(a) + " " + Arrays.binarySearch(a, 4) + " " + Arrays.binarySearch(a, 9));
        int[] b = Arrays.copyOf(a, 7);
        Arrays.fill(b, 2, 5, 8);
        System.out.println(Arrays.toString(b) + " " + Arrays.equals(a, new int[] {5, 1, 2, 4, 3}));
        int[] c = new int[5];
        System.arraycopy(a, 0, c, 1, 3);
        System.out.println(Arrays.toString(c));
        String[] s = {"b", "a", "c"};
        Arrays.sort(s, Comparator.reverseOrder());
        System.out.println(Arrays.toString(s) + " " + Arrays.asList(s));
        System.out.println(Arrays.deepToString(new Object[] {new int[] {1, 2}, new String[][] {{"x"}}}));
        System.out.println(Objects.equals(null, null) + " " + Objects.hashCode(null) + " " + Objects.hash("a", 1, true)
                + " " + Objects.toString(null, "fallback") + " " + Objects.requireNonNullElse(null, "d"));
        try {
            Objects.requireNonNull(null, "must not be null");
        } catch (NullPointerException e) {
            System.out.println("npe:" + e.getMessage());
        }
        Object o = "hello";
        String cast = String.class.cast(o);
        System.out.println(cast + " " + String.class.isInstance(o) + " " + Number.class.isAssignableFrom(Integer.class));
        System.out.println(ArrayList.class.getSuperclass() + " " + Runnable.class.isInterface()
                + " " + Map.Entry.class.getName() + " " + int[].class.getComponentType() + " " + int[].class.isArray());
        System.out.println(java.util.Map.class.getSimpleName() + " " + Base.class.getEnclosingClass()
                + " " + Point.class.isRecord() + " " + Point.class.getRecordComponents().length);
        System.out.println(java.lang.annotation.Retention.class.getAnnotations().length >= 1);
        System.out.println(Modifier.toString(String.class.getModifiers()));
    }

    static void valuesAndTypes() throws Exception {
        Point p = new Point(1, 2), q = new Point(1, 2);
        System.out.println(p + " " + p.equals(q) + " " + (p.hashCode() == q.hashCode())
                + " " + p.compareTo(new Point(1, 3)));
        System.out.println(p == q);
        try {
            new Point(-1000, 0);
        } catch (IllegalArgumentException e) {
            System.out.println("record-ctor:" + e.getMessage());
        }
        System.out.println(Arrays.toString(Color.values()) + " " + Color.valueOf("BLUE").ordinal()
                + " " + Color.GREEN.name() + " " + Color.RED.getDeclaringClass());
        Shape s = new Circle(1.5);
        String kind = switch (s) {
            case Circle c -> "circle:" + c.r();
            case Square sq -> "square:" + sq.s();
        };
        System.out.println(kind + " " + (s instanceof Shape) + " " + (s instanceof Circle));
        System.out.println(describe("abcdef") + " " + describe(5) + " " + describe(-1) + " " + describe("x"));
        Supplier<String> sup = () -> "lambda" + 1;
        Function<String, Integer> len = String::length;
        System.out.println(sup.get() + " " + len.apply("abcd"));
    }

    static void exceptions() {
        try {
            Object o = "x";
            Integer i = (Integer) o;
            System.out.println(i);
        } catch (ClassCastException e) {
            System.out.println("cce:" + e.getMessage());
        }
        try {
            int[] a = new int[2];
            a[2] = 1;
        } catch (ArrayIndexOutOfBoundsException e) {
            System.out.println("aioobe:" + e.getMessage());
        }
        try {
            int z = 0;
            System.out.println(10 / z);
        } catch (ArithmeticException e) {
            System.out.println("arith:" + e.getMessage());
        }
        try {
            String s = null;
            System.out.println(s.length());
        } catch (NullPointerException e) {
            System.out.println("npe-msg:" + e.getMessage());
        }
        try {
            throw new IllegalStateException("outer", new IllegalArgumentException("inner"));
        } catch (RuntimeException e) {
            System.out.println(e.getMessage() + " " + e.getCause().getMessage()
                    + " " + e.getCause().getClass().getSimpleName());
        }
        try {
            throw new CustomException("custom", null);
        } catch (CustomException e) {
            System.out.println(e.getMessage() + " " + e.getCause());
        }
        try {
            try {
                throw new RuntimeException("first");
            } finally {
                System.out.println("finally-ran");
            }
        } catch (RuntimeException e) {
            System.out.println("caught:" + e.getMessage());
        }
        try {
            try (AutoCloseable c = () -> System.out.println("closed")) {
                System.out.println("in-resource");
            }
        } catch (Exception e) {
            System.out.println("unexpected:" + e);
        }
        try {
            throw new Error("err");
        } catch (Error e) {
            System.out.println(e.getClass().getSimpleName() + ":" + e.getMessage());
        }
    }

    static class CustomException extends Exception {
        CustomException(String message, Throwable cause) { super(message, cause); }
    }

    public static void main(String[] args) throws Exception {
        Locale.setDefault(Locale.ROOT);
        strings();
        builders();
        boxes();
        math();
        arraysAndObjects();
        valuesAndTypes();
        exceptions();
    }
}
