// Nested classes: inner classes reaching outer fields and private members (nestmates),
// Outer.this, shadowing, inner class of an inner class, anonymous classes capturing
// locals and extending abstract classes with constructor arguments, local classes
// capturing effectively-final variables, static nested access to private statics,
// inner class instantiation through another outer instance, and interfaces nested in
// classes.
import java.util.*;

public class InnerClasses {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    private int secret = 42;
    private static int staticSecret = 7;
    private String name;
    InnerClasses(String name) { this.name = name; }
    private String hidden() { return "hidden-" + name; }

    class Inner {
        int secret = 1;
        String show() { return "inner.secret=" + secret + " outer.secret=" + InnerClasses.this.secret + " " + hidden() + " name=" + name; }
        void bump() { InnerClasses.this.secret++; staticSecret++; }
        class InnerInner {
            String show() { return "deep " + name + " " + secret + " " + InnerClasses.this.secret; }
        }
    }
    static class Nested {
        private int priv = 5;
        String peek(InnerClasses o) { return "nested sees " + o.secret + " " + staticSecret + " " + o.hidden(); }
    }
    static abstract class Greeter {
        final String greeting;
        Greeter(String g) { greeting = g; }
        abstract String greet(String who);
    }
    interface Counter { int next(); }
    static Counter makeCounter(int start) {
        int[] state = {start};
        return new Counter() {
            int calls;
            public int next() { calls++; return state[0]++ * 10 + calls; }
        };
    }

    public static void main(String[] args) {
        InnerClasses a = new InnerClasses("A"), b = new InnerClasses("B");
        InnerClasses.Inner ia = a.new Inner();
        InnerClasses.Inner ib = b.new Inner();
        p("inner", ia.show() + " | " + ib.show());
        ia.bump();
        ia.bump();
        p("inner mutates outer", a.secret + " " + b.secret + " " + staticSecret);
        InnerClasses.Inner.InnerInner deep = ia.new InnerInner();
        p("inner inner", deep.show());
        p("nested private", new Nested().peek(b) + " " + new Nested().priv);
        String suffix = "!";
        int times = 2;
        Greeter g = new Greeter("Hello") {
            String greet(String who) { return (greeting + " " + who + suffix).repeat(times); }
        };
        p("anonymous", g.greet("you") + " " + g.getClass().getSuperclass().getSimpleName());
        Counter c1 = makeCounter(1), c2 = makeCounter(100);
        p("anonymous state", c1.next() + " " + c1.next() + " " + c2.next() + " " + c1.next());
        int base = 1000;
        class Local {
            final int v;
            Local(int v) { this.v = v; }
            int total() { return v + base + times; }
            Local plus(Local o) { return new Local(v + o.v); }
        }
        p("local class", new Local(1).plus(new Local(2)).total());
        List<Runnable> rs = new ArrayList<>();
        StringBuilder out = new StringBuilder();
        for (int i = 0; i < 3; i++) {
            final int k = i;
            rs.add(new Runnable() { public void run() { out.append("r").append(k).append(' '); } });
        }
        for (Runnable r : rs) r.run();
        p("anonymous in loop", out);
        Object anon = new Object() { int x = 5; @Override public String toString() { return "anon x=" + x; } };
        p("anon toString", anon);
        var withField = new Object() { int hidden = 9; int twice() { return hidden * 2; } };
        p("var anonymous members", withField.hidden + " " + withField.twice());
        p("this escape inner", a.makeInnerFromMethod().show());
        p("inner in static ctx via instance", new InnerClasses("C").new Inner().show());
        Iterator<Integer> it = a.range(3);
        StringBuilder sb = new StringBuilder();
        while (it.hasNext()) sb.append(it.next());
        p("iterator inner", sb);
        p("shadowing", a.shadow(1));
        Comparator<String> cmp = new Comparator<>() { public int compare(String x, String y) { return y.compareTo(x); } };
        List<String> l = new ArrayList<>(List.of("a", "c", "b"));
        l.sort(cmp);
        p("diamond anonymous", l);
        p("nested interface", new Impl().v());
    }
    Inner makeInnerFromMethod() { return new Inner(); }
    Iterator<Integer> range(int n) {
        return new Iterator<Integer>() {
            int i = 0;
            public boolean hasNext() { return i < n; }
            public Integer next() { return i++ + secret; }
        };
    }
    String shadow(int secret) {
        class Shadow { int secret = 99; String s() { return secret + " " + InnerClasses.this.secret; } }
        return secret + " " + new Shadow().s() + " " + this.secret;
    }
    interface NestedIface { int v(); }
    static class Impl implements NestedIface { public int v() { return 123; } }
}
