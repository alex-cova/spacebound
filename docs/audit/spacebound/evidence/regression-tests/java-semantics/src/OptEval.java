// Evaluation order and exception precedence that an optimizer must preserve:
// left-to-right operands and arguments with side effects, array store order (array
// reference, index, value, then null/bounds/store checks), compound assignment saving
// the left value first, which of several possible exceptions wins (null receiver vs
// bad index vs division), null checks on the result of a call, side effects before a
// failing division, i = i++ puzzles, and short-circuit operators.
public class OptEval {
    static StringBuilder log = new StringBuilder();
    static int t(String s, int v) { log.append(s).append(' '); return v; }
    static int[] arr(String s, int[] a) { log.append(s).append(' '); return a; }
    static Object obj(String s, Object o) { log.append(s).append(' '); return o; }
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    static String flush() { String s = log.toString().trim(); log.setLength(0); return s; }
    static int f3(int a, int b, int c) { return a * 100 + b * 10 + c; }
    static int[] data = {1, 2, 3};
    static class Node { int v; Node next; int[] a; Node self() { log.append("self "); return this; } }
    static Node nullNode() { log.append("nullNode "); return null; }
    int field;

    public static void main(String[] args) {
        int x = t("a", 1) + t("b", 2) * t("c", 3);
        p("operands", x + " " + flush());
        x = f3(t("1", 1), t("2", 2), t("3", 3));
        p("arguments", x + " " + flush());
        int[] a = {0, 0, 0};
        arr("array", a)[t("index", 1)] = t("value", 5);
        p("array store order", a[1] + " " + flush());
        try {
            arr("nullarray", null)[t("index", 1)] = t("value", 5);
        } catch (NullPointerException e) { p("null array store: value evaluated before NPE", flush()); }
        try {
            arr("array", a)[t("badindex", 7)] = t("value", 5);
        } catch (ArrayIndexOutOfBoundsException e) { p("bad index store: value evaluated before AIOOBE", flush() + " " + e.getMessage()); }
        try {
            Object[] strs = new String[1];
            ((Object[]) obj("strs", strs))[t("i0", 0)] = obj("integer", 1);
        } catch (ArrayStoreException e) { p("array store exception after both", flush()); }
        try {
            arr("nullarray", null)[t("badindex", 7)] = t("div", 1 / zero());
        } catch (ArithmeticException e) { p("null+bad index+div: div wins", flush()); }
        catch (RuntimeException e) { p("null+bad index+div: WRONG " + e, flush()); }
        try {
            int v = arr("nullarray", null)[t("badindex", 7)];
        } catch (NullPointerException e) { p("null+bad index load: NPE wins", flush()); }
        catch (RuntimeException e) { p("null+bad index load: WRONG " + e, flush()); }
        int[] b = {10, 20};
        int i = 0;
        b[i] = i = 1;
        p("b[i] = i = 1", b[0] + " " + b[1] + " " + i);
        i = 0;
        i = i++ + ++i;
        p("i = i++ + ++i", i);
        i = 5;
        i = i++;
        p("i = i++", i);
        i = 1;
        i += i++ + i++;
        p("i += i++ + i++", i);
        int[] c = {1};
        c[0] += bump(c);
        p("c[0] += bump(c) saves left first", c[0]);
        int k = 0;
        int[] d = {0, 0, 0};
        d[k++] = d[k++] + 10 + k;
        p("d[k++] = d[k++] + 10 + k", d[0] + " " + d[1] + " " + k);
        OptEval o = new OptEval();
        o.field = 5;
        o.field += setField(o);
        p("field += call that writes field", o.field);
        try {
            Node n = nullNode();
            n.v = t("rhs", 3);
        } catch (NullPointerException e) { p("putfield null: rhs evaluated first", flush()); }
        try {
            int v = nullNode().next.v;
        } catch (NullPointerException e) { p("call result null check", flush() + " " + e.getMessage()); }
        try {
            nullNode().self();
        } catch (NullPointerException e) { p("invoke on null result", flush()); }
        try {
            int r = t("left", 1) / t("zero", zero());
        } catch (ArithmeticException e) { p("division after both operands", flush()); }
        try {
            int r = t("left", 1) / zero() + t("after", 1);
        } catch (ArithmeticException e) { p("division before later operand", flush()); }
        try {
            f3(t("1", 1), 1 / zero(), t("3", 3));
        } catch (ArithmeticException e) { p("argument exception stops later args", flush()); }
        try {
            String s = null;
            s.length();
        } catch (NullPointerException e) { p("dead result NPE", "thrown"); }
        boolean sc = t("l", 0) == 1 && t("r", 1) == 1;
        boolean sc2 = t("l", 1) == 1 || t("r", 1) == 1;
        boolean nsc = t("l", 0) == 1 & t("r", 1) == 1;
        p("short circuit", sc + " " + sc2 + " " + nsc + " " + flush());
        int tern = t("cond", 1) == 1 ? t("then", 2) : t("else", 3);
        p("ternary", tern + " " + flush());
        String cat = "" + t("x", 1) + t("y", 2) + (log.length() > 0 ? "|" + flush() : "");
        p("concat args in order", cat);
        long ll = t("long", 1) + (long) t("int", 2) * t("mul", 3);
        p("mixed width", ll + " " + flush());
        Node n = new Node();
        n.a = new int[2];
        n.self().a[t("idx", 1)] = t("val", 9);
        p("field array store", n.a[1] + " " + flush());
        int[][] grid = new int[2][2];
        grid[t("row", 1)][t("col", 0)] = t("v", 4);
        p("2d store order", grid[1][0] + " " + flush());
        try {
            grid[t("row", 5)][t("col", 0)] = t("v", 4);
        } catch (ArrayIndexOutOfBoundsException e) { p("2d bad row: col and v not evaluated?", flush() + " " + e.getMessage()); }
        try {
            grid[t("row", 1)][t("col", 5)] = t("v", 4);
        } catch (ArrayIndexOutOfBoundsException e) { p("2d bad col: v evaluated first", flush() + " " + e.getMessage()); }
        try {
            data[t("i", 3)] += t("rhs", 1);
        } catch (ArrayIndexOutOfBoundsException e) { p("compound array bad index: rhs not evaluated", flush()); }
        try {
            Node nn = null;
            nn.v += t("rhs", 1);
        } catch (NullPointerException e) { p("compound field null: rhs not evaluated", flush()); }
        Integer boxed = null;
        try {
            int r = t("before", 1) + boxed;
        } catch (NullPointerException e) { p("unboxing NPE after left operand", flush()); }
        p("method receiver first", recv("recv").m(t("arg", 1)) + " " + flush());
        try {
            ((OptEval) null).m(t("arg", 1));
        } catch (NullPointerException e) { p("null receiver: arg evaluated first", flush()); }
        try {
            obj("obj", null).hashCode();
        } catch (NullPointerException e) { p("null receiver invokevirtual", flush()); }
        StringBuilder sb = null;
        try {
            sb.append(t("arg", 1));
        } catch (NullPointerException e) { p("null StringBuilder receiver: arg first", flush()); }
        try {
            int[] none = null;
            int len = none.length + t("after", 1);
        } catch (NullPointerException e) { p("arraylength NPE before later operand", flush()); }
        p("compare long with side effects", (t("a", 3) > t("b", 2)) + " " + flush());
    }
    static OptEval recv(String s) { log.append(s).append(' '); return new OptEval(); }
    int m(int a) { log.append("m ").append(' '); return a + 1; }
    static int zero() { return 0; }
    static int bump(int[] c) { c[0] = 100; return 1; }
    static int setField(OptEval o) { o.field = 100; return 1; }
}
