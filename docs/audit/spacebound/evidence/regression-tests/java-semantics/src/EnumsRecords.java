// Enums (values, valueOf, ordinal, compareTo, constant-specific bodies, abstract
// methods, fields, switch, EnumMap/EnumSet, valueOf errors) and records (accessors,
// equals/hashCode/toString, compact constructors with validation, static members,
// nested records, arrays and doubles in components, overriding accessors).
import java.util.*;

public class EnumsRecords {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    enum Planet {
        MERCURY(3.303e+23, 2.4397e6), EARTH(5.976e+24, 6.37814e6), JUPITER(1.9e+27, 7.1492e7);
        private final double mass, radius;
        Planet(double mass, double radius) { this.mass = mass; this.radius = radius; }
        double gravity() { return 6.67300E-11 * mass / (radius * radius); }
    }
    enum Op {
        PLUS("+") { int apply(int a, int b) { return a + b; } },
        TIMES("*") { int apply(int a, int b) { return a * b; } @Override public String toString() { return "times!"; } };
        final String sym;
        Op(String s) { sym = s; }
        abstract int apply(int a, int b);
    }
    enum Empty { }
    enum Single { ONLY; static int count; Single() { } }
    interface Labeled { String label(); }
    enum Level implements Labeled { LOW, HIGH; public String label() { return name().toLowerCase(); } }
    record Point(int x, int y) {
        Point {
            if (x < 0) throw new IllegalArgumentException("x < 0: " + x);
        }
        Point(int both) { this(both, both); }
        static Point origin() { return new Point(0, 0); }
        double dist() { return Math.sqrt(x * x + y * y); }
    }
    record Named(String name, double value, int[] data, List<String> tags) { }
    record Overrides(String s) {
        @Override public String s() { return "[" + s + "]"; }
        @Override public String toString() { return "Overrides!"; }
    }
    record Outer(Point a, Point b) { }
    record Empty2() { }
    record Generic<T extends Comparable<T>>(T value) implements Comparable<Generic<T>> {
        public int compareTo(Generic<T> o) { return value.compareTo(o.value); }
    }
    record Doubles(double d, float f) { }

    public static void main(String[] args) {
        p("values", Arrays.toString(Planet.values()) + " " + Planet.values().length + " " + (Planet.values() != Planet.values()));
        for (Planet pl : Planet.values()) p("planet " + pl.ordinal(), pl.name() + " " + String.format("%.2f", pl.gravity()));
        p("valueOf", Planet.valueOf("EARTH") + " " + (Planet.valueOf("EARTH") == Planet.EARTH) + " " + Enum.valueOf(Planet.class, "JUPITER").ordinal());
        try { Planet.valueOf("PLUTO"); } catch (IllegalArgumentException e) { p("valueOf bad", e.getMessage()); }
        try { Planet.valueOf(null); } catch (NullPointerException e) { p("valueOf null", e.getMessage()); }
        p("compareTo", Planet.MERCURY.compareTo(Planet.JUPITER) + " " + Planet.EARTH.compareTo(Planet.EARTH));
        p("constant bodies", Op.PLUS.apply(3, 4) + " " + Op.TIMES.apply(3, 4) + " " + Op.TIMES + " " + Op.TIMES.name() + " " + Op.PLUS.sym + " " + Op.TIMES.getClass().getSuperclass().getSimpleName() + " " + Op.TIMES.getDeclaringClass().getSimpleName() + " " + (Op.TIMES.getClass() == Op.class));
        p("empty enum", Empty.values().length + " " + Single.values().length + " " + Single.ONLY.ordinal());
        p("interface enum", Level.HIGH.label() + " " + ((Labeled) Level.LOW).label());
        EnumMap<Planet, String> em = new EnumMap<>(Planet.class);
        em.put(Planet.JUPITER, "big");
        em.put(Planet.MERCURY, "small");
        p("EnumMap", em + " " + em.containsKey(Planet.EARTH) + " " + em.keySet());
        EnumSet<Planet> es = EnumSet.of(Planet.JUPITER, Planet.MERCURY);
        p("EnumSet", es + " " + EnumSet.complementOf(es) + " " + EnumSet.allOf(Level.class) + " " + EnumSet.noneOf(Planet.class) + " " + EnumSet.range(Planet.MERCURY, Planet.EARTH));
        p("enum hash consistency", (Planet.EARTH.hashCode() == Planet.EARTH.hashCode()) + " " + Planet.EARTH.equals(Planet.EARTH) + " " + (Planet.EARTH.hashCode() == System.identityHashCode(Planet.EARTH)));
        Map<Level, Integer> hm = new HashMap<>();
        hm.put(Level.LOW, 1);
        p("enum in HashMap", hm.get(Level.LOW));
        StringBuilder sb = new StringBuilder();
        for (Op o : Op.values()) {
            switch (o) { case PLUS -> sb.append("plus "); case TIMES -> sb.append("times "); }
        }
        p("switch on constant-body enum", sb);
        p("describeConstable", Planet.EARTH.describeConstable().isPresent());

        Point pt = new Point(3, 4);
        p("record basics", pt + " " + pt.x() + " " + pt.y() + " " + pt.dist() + " " + new Point(5) + " " + Point.origin());
        p("record equals", pt.equals(new Point(3, 4)) + " " + pt.equals(new Point(4, 3)) + " " + (pt.hashCode() == new Point(3, 4).hashCode()) + " " + pt.equals(null) + " " + pt.equals("x"));
        p("record hashCode value", pt.hashCode() + " " + new Point(0, 0).hashCode() + " " + new Empty2().hashCode());
        try { new Point(-1, 0); } catch (IllegalArgumentException e) { p("compact ctor", e.getMessage()); }
        int[] data = {1, 2};
        Named n1 = new Named("a", 1.5, data, List.of("t"));
        Named n2 = new Named("a", 1.5, data, List.of("t"));
        Named n3 = new Named("a", 1.5, new int[]{1, 2}, List.of("t"));
        p("record with array", n1.equals(n2) + " " + n1.equals(n3) + " " + n1.toString().startsWith("Named[name=a, value=1.5, data=[I@") + " " + n1.toString().endsWith(", tags=[t]]"));
        Named nulls = new Named(null, Double.NaN, null, null);
        p("record nulls", nulls + " " + nulls.equals(new Named(null, Double.NaN, null, null)) + " " + (nulls.hashCode() == new Named(null, Double.NaN, null, null).hashCode()));
        p("record -0.0", new Doubles(0.0, 0.0f).equals(new Doubles(-0.0, 0.0f)) + " " + new Doubles(Double.NaN, Float.NaN).equals(new Doubles(Double.NaN, Float.NaN)) + " " + new Doubles(-0.0, -0.0f));
        Overrides ov = new Overrides("v");
        p("record overrides", ov + " " + ov.s() + " " + ov.equals(new Overrides("v")));
        Outer o = new Outer(new Point(1, 2), new Point(3, 4));
        p("nested record", o + " " + o.equals(new Outer(new Point(1, 2), new Point(3, 4))));
        p("empty record", new Empty2() + " " + new Empty2().equals(new Empty2()));
        List<Generic<String>> gl = new ArrayList<>(List.of(new Generic<>("b"), new Generic<>("a")));
        Collections.sort(gl);
        p("generic record", gl);
        p("record class", Point.class.isRecord() + " " + Point.class.getRecordComponents().length + " " + Point.class.getRecordComponents()[1].getName() + " " + Point.class.getSuperclass().getName());
        Set<Point> set = new HashSet<>(List.of(new Point(1, 1), new Point(1, 1), new Point(2, 2)));
        p("record in HashSet", set.size() + " " + set.contains(new Point(2, 2)));
        Map<Point, String> tm = new TreeMap<>(Comparator.comparingInt(Point::x).thenComparingInt(Point::y));
        tm.put(new Point(2, 1), "b");
        tm.put(new Point(1, 5), "a");
        p("record TreeMap", tm);
    }
}
