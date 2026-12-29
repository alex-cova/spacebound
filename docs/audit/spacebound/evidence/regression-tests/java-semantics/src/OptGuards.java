// Redundant-check elimination traps (the --java-ir lowering drops a null check or a
// class-initialization guard "already done on every path"): a guard that ran but threw
// is not a guard that passed. After a caught ExceptionInInitializerError the next access
// must throw NoClassDefFoundError; after a caught NullPointerException the next access
// through the same null reference must throw again; the same inside loops and after
// ifnull branches that merge; plus init guards across branches where only one path
// initialized the class.
public class OptGuards {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    static class Node { int v; Node next; int get() { return v; } }
    static Node nothing() { return null; }

    static String initTwiceInOneMethod() {
        StringBuilder sb = new StringBuilder();
        int a;
        try { a = Bad1.v; sb.append("first ok?! "); } catch (ExceptionInInitializerError e) { a = -1; sb.append("EIIE "); }
        try { a += Bad1.v; sb.append("second read ").append(a); } catch (NoClassDefFoundError e) { sb.append("NCDFE"); }
        return sb.toString();
    }
    static String initInLoop() {
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < 3; i++) {
            try { sb.append(Bad2.v).append(' '); }
            catch (ExceptionInInitializerError e) { sb.append("EIIE "); }
            catch (NoClassDefFoundError e) { sb.append("NCDFE "); }
        }
        return sb.toString().trim();
    }
    static String initStaticCallTwice() {
        StringBuilder sb = new StringBuilder();
        try { Bad3.m(); sb.append("call ok?! "); } catch (ExceptionInInitializerError e) { sb.append("EIIE "); }
        try { Bad3.m(); sb.append("call ok?!"); } catch (NoClassDefFoundError e) { sb.append("NCDFE"); }
        return sb.toString();
    }
    static String initNewTwice() {
        StringBuilder sb = new StringBuilder();
        try { new Bad4(); sb.append("new ok?! "); } catch (ExceptionInInitializerError e) { sb.append("EIIE "); }
        try { new Bad4(); sb.append("new ok?!"); } catch (NoClassDefFoundError e) { sb.append("NCDFE"); }
        return sb.toString();
    }
    static String initPutTwice() {
        StringBuilder sb = new StringBuilder();
        try { Bad5.v = 1; sb.append("put ok?! "); } catch (ExceptionInInitializerError e) { sb.append("EIIE "); }
        try { Bad5.v = 2; sb.append("put ok?!"); } catch (NoClassDefFoundError e) { sb.append("NCDFE"); }
        return sb.toString();
    }
    static String nullTwice() {
        StringBuilder sb = new StringBuilder();
        Node n = nothing();
        try { n.v = 1; sb.append("write ok?! "); } catch (NullPointerException e) { sb.append("NPE1 "); }
        try { n.v = 2; sb.append("write ok?!"); } catch (NullPointerException e) { sb.append("NPE2 "); }
        try { sb.append(n.v); } catch (NullPointerException e) { sb.append("NPE3 "); }
        try { sb.append(n.get()); } catch (NullPointerException e) { sb.append("NPE4"); }
        return sb.toString();
    }
    static String nullInLoop() {
        StringBuilder sb = new StringBuilder();
        Node n = nothing();
        for (int i = 0; i < 3; i++) {
            try { n.v += i; sb.append("ok?! "); } catch (NullPointerException e) { sb.append("NPE "); }
        }
        return sb.toString().trim();
    }
    static String nullArrayTwice() {
        StringBuilder sb = new StringBuilder();
        int[] a = null;
        try { a[0] = 1; } catch (NullPointerException e) { sb.append("NPE1 "); }
        try { sb.append(a.length); } catch (NullPointerException e) { sb.append("NPE2 "); }
        try { a[0]++; } catch (NullPointerException e) { sb.append("NPE3"); }
        return sb.toString();
    }
    static String mergeAfterIfnull(boolean flag) {
        Node n = flag ? new Node() : nothing();
        if (n != null) n.v = 5;
        try { return "read " + n.v; } catch (NullPointerException e) { return "NPE after merge"; }
    }
    static String partialInit(boolean flag) {
        StringBuilder sb = new StringBuilder();
        if (flag) sb.append(Late.v).append(' ');
        sb.append("then ").append(Late.w);
        return sb.toString();
    }
    static String nullAfterReassign() {
        Node n = new Node();
        n.v = 3;
        int first = n.v;
        n = nothing();
        try { return first + " " + n.v; } catch (NullPointerException e) { return first + " NPE after reassign"; }
    }
    static String divTwice(int d) {
        StringBuilder sb = new StringBuilder();
        try { sb.append(10 / d); } catch (ArithmeticException e) { sb.append("AE1 "); }
        try { sb.append(20 / d); } catch (ArithmeticException e) { sb.append("AE2"); }
        return sb.toString();
    }
    static String castTwice(Object o) {
        StringBuilder sb = new StringBuilder();
        try { sb.append(((String) o).length()); } catch (ClassCastException e) { sb.append("CCE1 "); }
        try { sb.append(((String) o).isEmpty()); } catch (ClassCastException e) { sb.append("CCE2"); }
        return sb.toString();
    }
    static String boundsTwice(int[] a, int i) {
        StringBuilder sb = new StringBuilder();
        try { sb.append(a[i]); } catch (ArrayIndexOutOfBoundsException e) { sb.append("AIOOBE1 "); }
        try { a[i] = 1; sb.append("stored?!"); } catch (ArrayIndexOutOfBoundsException e) { sb.append("AIOOBE2"); }
        return sb.toString();
    }

    public static void main(String[] args) {
        p("init twice", initTwiceInOneMethod());
        p("init in loop", initInLoop());
        p("static call twice", initStaticCallTwice());
        p("new twice", initNewTwice());
        p("put twice", initPutTwice());
        p("null twice", nullTwice());
        p("null in loop", nullInLoop());
        p("null array twice", nullArrayTwice());
        p("merge after ifnull", mergeAfterIfnull(true) + " | " + mergeAfterIfnull(false));
        p("partial init", partialInit(false) + " | " + partialInit(true));
        p("null after reassign", nullAfterReassign());
        p("div twice", divTwice(0) + " | " + divTwice(5));
        p("cast twice", castTwice(5) + " | " + castTwice("abc"));
        p("bounds twice", boundsTwice(new int[2], 2) + " | " + boundsTwice(new int[3], 1));
    }
}
class Bad1 { static int v; static { if (v == 0) throw new IllegalStateException("Bad1"); } }
class Bad2 { static int v; static { if (v == 0) throw new IllegalStateException("Bad2"); } }
class Bad3 { static { if (Bad3.class != null) throw new IllegalStateException("Bad3"); } static void m() { } }
class Bad4 { static { if (Bad4.class != null) throw new IllegalStateException("Bad4"); } }
class Bad5 { static int v; static { if (v == 0) throw new IllegalStateException("Bad5"); } }
class Late { static int v = 1, w = 2; static { System.out.println("  Late.<clinit>"); } }
