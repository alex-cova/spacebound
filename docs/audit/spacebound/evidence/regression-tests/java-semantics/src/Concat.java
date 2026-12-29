// invokedynamic string concatenation (makeConcatWithConstants): every primitive type,
// boxed values, null String/Object, toString() returning null, char vs int, literals
// containing the recipe tag characters \u0001 and \u0002, many arguments (javac splits
// past 200 slots), evaluation order with side effects, a throwing toString, compound
// += on Strings, and String.valueOf/concat/join equivalents.
public class Concat {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    static int counter;
    static int next() { return ++counter; }
    static class NullToString { public String toString() { return null; } }
    static class Throwing { public String toString() { throw new IllegalStateException("toString failed"); } }
    static class Mutable { int v; public String toString() { return "M" + v; } }

    public static void main(String[] args) {
        boolean z = true; byte b = -5; short s = 300; char c = 'Q'; int i = -42; long l = Long.MIN_VALUE;
        float f = 1.0f / 3; double d = -0.0; String str = "str"; String nul = null; Object onul = null;
        Integer boxed = 7; Character bc = 'x'; Double bd = Double.NaN; Object obj = new StringBuilder("sb");
        p("all prims", "" + z + b + s + c + i + l + f + d);
        p("with sep", z + "," + b + "," + s + "," + c + "," + i + "," + l + "," + f + "," + d + "," + str + "," + nul + "," + onul);
        p("boxed", boxed + "|" + bc + "|" + bd + "|" + obj);
        p("char arithmetic vs concat", c + 1 + "|" + (char) (c + 1) + "|" + "" + c + 1 + "|" + ('a' + 'b') + "|" + "" + 'a' + 'b');
        p("int arithmetic first", 1 + 2 + "x" + 1 + 2);
        p("special floats", "" + Float.NaN + Double.POSITIVE_INFINITY + Float.MIN_VALUE + Double.MAX_VALUE + (float) 1e10 + 1e-5 + 100.0 + 1e7);
        p("null toString", "a" + new NullToString() + "b");
        p("tags", "\u0001" + i + "\u0002" + str + "\u0001\u0002");
        p("tags length", ("\u0001" + i + "\u0002").length());
        p("unicode", "é" + c + "😀" + '\u00e9' + "\u4e2d");
        String big = "" + i + i + i + i + i + i + i + i + i + i + i + i + i + i + i + i + i + i + i + i
                + l + l + l + l + l + l + l + l + l + l + l + l + l + l + l + l + l + l + l + l
                + d + d + d + d + d + d + d + d + d + d + d + d + d + d + d + d + d + d + d + d
                + l + l + l + l + l + l + l + l + l + l + l + l + l + l + l + l + l + l + l + l
                + l + l + l + l + l + l + l + l + l + l + l + l + l + l + l + l + l + l + l + l
                + str + str + str + str + str + str + str + str + str + str + str + str + str + str + str + str + str + str + str + str
                + c + c + c + c + c + c + c + c + c + c + c + c + c + c + c + c + c + c + c + c;
        p("many args length", big.length() + " " + big.hashCode());
        counter = 0;
        p("eval order", "" + next() + "," + next() + "," + next() + "," + counter);
        Mutable m = new Mutable();
        p("toString timing", "" + m + (m.v = 5) + m);
        StringBuilder sb = new StringBuilder("A");
        p("builder arg then mutate", "" + sb + sb.append("B") + sb);
        try {
            String r = "x" + new Throwing() + next();
            p("throwing toString", r);
        } catch (IllegalStateException e) {
            p("throwing toString", e.getMessage() + " counter=" + counter);
        }
        String acc = "";
        for (int k = 0; k < 5; k++) acc += k;
        acc += null;
        acc += 'c';
        acc += 1.5f;
        p("compound +=", acc);
        String[] arr = {"a"};
        arr[0] += "b" + arr[0];
        p("array element +=", arr[0]);
        p("valueOf", String.valueOf(z) + String.valueOf(c) + String.valueOf(i) + String.valueOf(l) + String.valueOf(f) + String.valueOf(d) + String.valueOf((Object) null) + String.valueOf(new char[]{'h', 'i'}) + String.valueOf(new char[]{'a', 'b', 'c'}, 1, 2));
        p("concat()", "a".concat("b").concat(""));
        p("join", String.join("|", "a", null, "c") + " " + String.join(",", java.util.List.of("x", "y")));
        final String K = "konst";
        p("constant folded", (K + 1 + 'c' + 2.5 + true) == ("konst1c2.5true"));
        String runtime = K + i;
        p("runtime not interned", (runtime == ("konst" + i)) + " " + runtime.equals("konst-42") + " " + (runtime.intern() == "konst-42"));
        char[] chars = {'c', 'h'};
        p("char array concat is object", ("" + chars).startsWith("[C@"));
        p("empty", "" + "" + "");
        p("long chain types", 1L + 2 + "|" + 1.5f + 2 + "|" + ((byte) 1 + (short) 2) + "|" + (char) 65 + (char) 66);
    }
}
