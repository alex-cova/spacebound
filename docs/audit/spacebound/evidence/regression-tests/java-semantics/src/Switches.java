// Switches: strings with hash collisions ("Aa"/"BB"), enums, Java 21 pattern switches
// over sealed hierarchies with record patterns, guards, case null, qualified enum
// constants, tableswitch/lookupswitch at Integer.MIN_VALUE/MAX_VALUE, char/byte/short
// selectors, switch expressions with yield, boxed selectors, fallthrough.
import java.util.*;

public class Switches {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    sealed interface Shape permits Circle, Rect, Tri { }
    record Circle(double r) implements Shape { }
    record Rect(double w, double h) implements Shape { }
    static final class Tri implements Shape { final int sides = 3; }
    record Pair<A, B>(A a, B b) { }
    record Point(int x, int y) { }
    record Line(Point from, Point to) { }
    enum Color { RED, GREEN, BLUE }
    sealed interface Animal permits Dog, Cat { }
    enum Dog implements Animal { REX, FIDO }
    enum Cat implements Animal { TOM }

    static int str(String s) {
        switch (s) {
            case "Aa": return 1;
            case "BB": return 2;
            case "AaAa": return 3;
            case "BBBB": return 4;
            case "AaBB": return 5;
            case "BBAa": return 6;
            case "": return 7;
            case "\u0000": return 8;
            default: return -1;
        }
    }
    static String strExpr(String s) {
        return switch (s) {
            case "a", "b" -> "ab";
            case "Ea", "FB" -> "collide";
            default -> { String t = s.toUpperCase(); yield "default:" + t; }
        };
    }
    static String color(Color c) {
        switch (c) {
            case RED: return "r";
            case GREEN:
            case BLUE: return "gb";
        }
        return "unreachable";
    }
    static int colorExpr(Color c) { return switch (c) { case RED -> 1; case GREEN -> 2; case BLUE -> 3; }; }
    static String shape(Shape s) {
        return switch (s) {
            case Circle c when c.r() > 10 -> "big circle";
            case Circle(double r) -> "circle " + r;
            case Rect(double w, double h) when w == h -> "square " + w;
            case Rect r -> "rect " + r.w() + "x" + r.h();
            case Tri t -> "tri " + t.sides;
        };
    }
    static String obj(Object o) {
        return switch (o) {
            case null -> "null!";
            case Integer i when i > 100 -> "big int " + i;
            case Integer i -> "int " + i;
            case Long l -> "long " + l;
            case String s when s.isEmpty() -> "empty string";
            case String s -> "string " + s.length();
            case int[] a -> "int[] " + a.length;
            case Color c -> "color " + c.ordinal();
            case Pair(String a, Integer b) -> "pair<String,Integer> " + a + b;
            case Pair(var a, Pair(var x, var y)) -> "nested pair " + a + x + y;
            case Pair<?, ?> pr -> "other pair " + pr;
            case Line(Point(var x1, var y1), Point(int x2, int y2)) when x1 == x2 -> "vertical line " + (y2 - y1);
            case Line l -> "line " + l;
            case CharSequence cs -> "charseq " + cs;
            default -> "other " + o.getClass().getSimpleName();
        };
    }
    static String nullDefault(String s) {
        return switch (s) {
            case "x" -> "x";
            case null, default -> "null or default";
        };
    }
    static String animal(Animal a) {
        return switch (a) {
            case Dog.REX -> "rex";
            case Dog d -> "dog " + d;
            case Cat.TOM -> "tom";
        };
    }
    static String table(int x) {
        switch (x) {
            case Integer.MIN_VALUE: return "MIN";
            case Integer.MIN_VALUE + 1: return "MIN+1";
            case -1: return "-1";
            case 0: return "0";
            case 1: return "1";
            case 2: return "2";
            case 3: return "3";
            case Integer.MAX_VALUE - 1: return "MAX-1";
            case Integer.MAX_VALUE: return "MAX";
            default: return "default";
        }
    }
    static String dense(int x) {
        switch (x) {
            case 10: return "ten"; case 11: return "eleven"; case 12: return "twelve"; case 13: return "thirteen";
            case 14: return "fourteen"; case 16: return "sixteen";
            default: return "d";
        }
    }
    static String denseNearMax(int x) {
        switch (x) {
            case Integer.MAX_VALUE - 3: return "a"; case Integer.MAX_VALUE - 2: return "b";
            case Integer.MAX_VALUE - 1: return "c"; case Integer.MAX_VALUE: return "d";
            default: return "-";
        }
    }
    static String denseNearMin(int x) {
        switch (x) {
            case Integer.MIN_VALUE: return "a"; case Integer.MIN_VALUE + 1: return "b";
            case Integer.MIN_VALUE + 2: return "c"; case Integer.MIN_VALUE + 3: return "d";
            default: return "-";
        }
    }
    static String chr(char c) {
        switch (c) { case 'a': return "a"; case '\uffff': return "max"; case '\u0000': return "nul"; case 'é': return "e-acute"; default: return "?"; }
    }
    static String byt(byte b) {
        switch (b) { case -128: return "min"; case -1: return "-1"; case 127: return "max"; default: return "?"; }
    }
    static String sht(short s) { return switch (s) { case -32768 -> "min"; case 32767 -> "max"; case 0 -> "zero"; default -> "?"; }; }
    static String boxedSel(Integer i) { switch (i) { case 1: return "one"; default: return "other"; } }
    static String fallthrough(int x) {
        StringBuilder sb = new StringBuilder();
        switch (x) {
            case 1: sb.append("1");
            case 2: sb.append("2");
            case 3: sb.append("3"); break;
            case 4: sb.append("4");
            default: sb.append("D");
        }
        return sb.toString();
    }
    static int yieldExpr(int k) {
        int r = switch (k % 4) {
            case 0: yield 100;
            case 1: { int t = k * 2; yield t; }
            case 2, 3: yield -k;
            default: yield -999;
        };
        return r;
    }
    static String longSwitchViaPattern(Object o) {
        return switch (o) {
            case Long l when l == Long.MIN_VALUE -> "Long.MIN";
            case Long l when l > Integer.MAX_VALUE -> "big long";
            case Long l -> "long";
            default -> "x";
        };
    }

    public static void main(String[] args) {
        String[] keys = {"Aa", "BB", "AaAa", "BBBB", "AaBB", "BBAa", "", "\u0000", "C#", "Ab", new String("Aa")};
        StringBuilder sb = new StringBuilder();
        for (String k : keys) sb.append(k.hashCode()).append(':').append(str(k)).append(' ');
        p("string switch", sb);
        p("string expr", strExpr("a") + " " + strExpr("b") + " " + strExpr("Ea") + " " + strExpr("FB") + " " + strExpr("zz") + " " + ("Ea".hashCode() == "FB".hashCode()));
        p("enum switch", color(Color.RED) + color(Color.GREEN) + color(Color.BLUE) + " " + colorExpr(Color.BLUE));
        List<Shape> shapes = List.of(new Circle(1), new Circle(11), new Rect(2, 2), new Rect(2, 3), new Tri());
        sb.setLength(0);
        for (Shape s : shapes) sb.append(shape(s)).append("; ");
        p("sealed pattern", sb);
        Object[] objs = {null, 5, 500, 7L, "", "abc", new int[3], Color.BLUE, new Pair<>("s", 1), new Pair<>(1, new Pair<>(2, 3)),
                new Pair<>(1, 2), new Line(new Point(1, 2), new Point(1, 9)), new Line(new Point(0, 0), new Point(1, 1)),
                new StringBuilder("sb"), 1.5, new Object[0]};
        sb.setLength(0);
        for (Object o : objs) sb.append(obj(o)).append("; ");
        p("object pattern", sb);
        p("case null, default", nullDefault(null) + " " + nullDefault("x") + " " + nullDefault("y"));
        p("qualified enum", animal(Dog.REX) + " " + animal(Dog.FIDO) + " " + animal(Cat.TOM));
        int[] vals = {Integer.MIN_VALUE, Integer.MIN_VALUE + 1, Integer.MIN_VALUE + 2, -2, -1, 0, 1, 2, 3, 4, Integer.MAX_VALUE - 2, Integer.MAX_VALUE - 1, Integer.MAX_VALUE};
        sb.setLength(0);
        for (int v : vals) sb.append(table(v)).append(',').append(denseNearMax(v)).append(',').append(denseNearMin(v)).append(' ');
        p("lookupswitch edges", sb);
        sb.setLength(0);
        for (int v = 8; v <= 18; v++) sb.append(dense(v)).append(' ');
        p("tableswitch", sb);
        p("char switch", chr('a') + chr('\uffff') + chr('\u0000') + chr('é') + chr('b'));
        p("byte switch", byt((byte) -128) + byt((byte) 255) + byt((byte) 127) + byt((byte) 1));
        p("short switch", sht((short) -32768) + sht((short) 32767) + sht((short) 0) + sht((short) 65535));
        p("boxed selector", boxedSel(1) + " " + boxedSel(2));
        try { boxedSel(null); } catch (NullPointerException e) { p("boxed null", "NPE"); }
        try { str(null); } catch (NullPointerException e) { p("string null", "NPE"); }
        try { color(null); } catch (NullPointerException e) { p("enum null", "NPE"); }
        try { shape(null); } catch (NullPointerException e) { p("pattern null no case", "NPE " + e.getMessage()); }
        p("fallthrough", fallthrough(1) + " " + fallthrough(2) + " " + fallthrough(3) + " " + fallthrough(4) + " " + fallthrough(5));
        p("yield", yieldExpr(4) + " " + yieldExpr(5) + " " + yieldExpr(6) + " " + yieldExpr(7) + " " + yieldExpr(-1));
        p("long pattern", longSwitchViaPattern(Long.MIN_VALUE) + " " + longSwitchViaPattern(1L << 40) + " " + longSwitchViaPattern(3L) + " " + longSwitchViaPattern("s"));
        Object o = new Point(3, 4);
        if (o instanceof Point(int x, int y) && x < y) p("instanceof record pattern", x + y);
        if (o instanceof Point pt) p("instanceof binding", pt.x());
        if (!(o instanceof String s2)) p("negated instanceof", "not string"); else p("negated instanceof", s2);
    }
}
