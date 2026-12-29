// Dispatch corner cases: private methods are not overridden even when nestmates call
// them with invokevirtual/invokeinterface (Java 11+ nest-based access), private
// interface methods vs a public method of the same name in the implementing class,
// interface methods implemented by an inherited superclass method, Object methods
// through interface references, abstract class + interface + default resolution,
// two interfaces declaring the same method, final methods, static vs instance with
// the same name in different classes, and super calls that skip an override.
import java.util.*;

public class Dispatch2 {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }

    static class Outer {
        private String p() { return "Outer.p"; }
        String callP() { return p(); }
        static class Sub extends Outer { String p() { return "Sub.p"; } }
        static class Peer { String callOn(Outer o) { return o.p(); } }
    }
    interface WithPrivate {
        private String helper() { return "WithPrivate.helper"; }
        default String run() { return helper(); }
    }
    static class HasHelper implements WithPrivate { public String helper() { return "HasHelper.helper"; } }
    interface Named { String name(); }
    static class BaseNamed { public String name() { return "BaseNamed.name"; } }
    static class InheritsImpl extends BaseNamed implements Named { }
    interface Twice1 { String same(); }
    interface Twice2 { String same(); }
    static class BothTwice implements Twice1, Twice2 { public String same() { return "BothTwice.same"; } }
    interface Def { default String d() { return "Def.d"; } }
    static abstract class AbsDef implements Def { public abstract String d(); }
    static class ConcreteDef extends AbsDef { public String d() { return "ConcreteDef.d"; } }
    static class PlainDef implements Def { }
    static class SubPlainDef extends PlainDef { public String d() { return "SubPlainDef.d"; } }
    static class A { String m() { return "A.m"; } String callM() { return m(); } final String f() { return "A.f(" + m() + ")"; } }
    static class B extends A { String m() { return "B.m"; } String superM() { return super.m(); } }
    static class C extends B { String m() { return "C.m"; } String superM() { return super.m() + "|" + super.superM(); } }
    static class GrandSuper { String g() { return "GrandSuper.g"; } }
    static class Mid extends GrandSuper { }
    static class Leaf extends Mid { String g() { return "Leaf.g+" + super.g(); } }
    static class ToStr implements Named { public String name() { return "x"; } public String toString() { return "ToStr!"; } }
    interface Counter { int count(); default int twice() { return count() * 2; } }
    enum Impl implements Counter { ONE { public int count() { return 1; } }, TWO { public int count() { return 2; } public int twice() { return 22; } } }
    static abstract class Animal { abstract String sound(); String speak() { return getClass().getSimpleName() + " says " + sound(); } }
    static class Dog extends Animal { String sound() { return "woof"; } }
    static class Puppy extends Dog { String sound() { return "yip"; } }
    static class Cat extends Animal { String sound() { return "meow"; } String speak() { return "Cat speaks: " + super.speak(); } }

    public static void main(String[] args) {
        Outer.Sub sub = new Outer.Sub();
        p("private not overridden (self call)", sub.callP());
        p("private via nestmate call on subclass instance", new Outer.Peer().callOn(sub));
        p("subclass method itself", sub.p());
        p("private interface method", new HasHelper().run() + " | " + new HasHelper().helper());
        Named n = new InheritsImpl();
        p("inherited implementation", n.name());
        Twice1 t1 = new BothTwice();
        Twice2 t2 = (Twice2) t1;
        p("same method two interfaces", t1.same() + " " + t2.same());
        Def d1 = new ConcreteDef(), d2 = new PlainDef(), d3 = new SubPlainDef();
        p("default resolution", d1.d() + " " + d2.d() + " " + d3.d());
        A a = new C();
        p("virtual chain", a.m() + " " + a.callM() + " " + a.f() + " " + ((B) a).superM());
        p("super skips Mid", new Leaf().g());
        Named ts = new ToStr();
        p("Object methods via interface", ts.toString() + " " + ts.equals(ts) + " " + (ts.hashCode() == System.identityHashCode(ts)) + " " + ts.getClass().getSimpleName());
        Counter c1 = Impl.ONE, c2 = Impl.TWO;
        p("enum constant bodies with default", c1.twice() + " " + c2.twice() + " " + c2.count());
        List<Animal> zoo = List.of(new Dog(), new Puppy(), new Cat());
        StringBuilder sb = new StringBuilder();
        for (Animal an : zoo) sb.append(an.speak()).append("; ");
        p("polymorphism", sb);
        Comparable<String> cs = "b";
        CharSequence seq = new StringBuilder("sb-seq");
        p("JDK interfaces", cs.compareTo("a") + " " + seq.length() + " " + seq.charAt(1) + " " + seq.subSequence(0, 2) + " " + seq);
        Object o = new int[]{1};
        p("array Object methods", (o.equals(o)) + " " + o.getClass().getSimpleName() + " " + (o.hashCode() == System.identityHashCode(o)));
        Iterable<Integer> it = List.of(1, 2, 3);
        int s = 0;
        for (int v : it) s += v;
        p("Iterable", s);
        Runnable r = Dispatch2::staticTarget;
        r.run();
        p("megamorphic loop", mega());
    }
    static void staticTarget() { p("static method ref", "ran"); }
    interface Shape { double area(); }
    record Sq(double s) implements Shape { public double area() { return s * s; } }
    record Ci(double r) implements Shape { public double area() { return 3 * r * r; } }
    record Tr(double b, double h) implements Shape { public double area() { return b * h / 2; } }
    static final class Hex implements Shape { public double area() { return 6; } }
    static String mega() {
        Shape[] shapes = {new Sq(2), new Ci(1), new Tr(3, 4), new Hex(), new Sq(1)};
        double total = 0;
        for (int i = 0; i < 1000; i++) total += shapes[i % shapes.length].area();
        return String.valueOf(total);
    }
}
