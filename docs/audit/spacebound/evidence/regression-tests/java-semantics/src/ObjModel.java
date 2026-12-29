// Object model: constructor/field initialization order, virtual calls from a
// superclass constructor, overriding, super calls, overloading (widening, boxing,
// varargs, null), virtual vs interface dispatch, default-method diamonds, static and
// instance field hiding, static method hiding, private methods, identity, instanceof
// and checkcast (arrays, interfaces) and ClassCastException messages.
import java.io.Serializable;
import java.util.*;

public class ObjModel {
    static StringBuilder log = new StringBuilder();
    static int mark(String s) { log.append(s).append(';'); return s.length(); }
    static void p(String k, Object v) { System.out.println(k + " = " + v); }

    static class Base {
        int x = mark("Base.x");
        String name = "base";
        static String sname = "Base.sname";
        { mark("Base.{}"); }
        Base() { mark("Base()"); show(); }
        Base(int v) { this(); mark("Base(int)" + v); }
        void show() { mark("Base.show"); }
        String who() { return "Base"; }
        static String sm() { return "Base.sm"; }
        private String priv() { return "Base.priv"; }
        String callPriv() { return priv(); }
        public String toString() { return "Base[" + who() + "]"; }
    }

    static class Derived extends Base {
        int y = mark("Derived.y");
        String s = "set";
        String name = "derived";
        static String sname = "Derived.sname";
        Derived() { super(7); mark("Derived()"); }
        @Override void show() { mark("Derived.show y=" + y + " s=" + s); }
        @Override String who() { return "Derived<" + super.who() + ">"; }
        static String sm() { return "Derived.sm"; }
        private String priv() { return "Derived.priv"; }
    }

    static class Deeper extends Derived {
        @Override String who() { return "Deeper<" + super.who() + ">"; }
    }

    interface Greeter { default String greet() { return "Greeter"; } }
    interface Polite extends Greeter { default String greet() { return "Polite+" + Greeter.super.greet(); } }
    interface Loud extends Greeter { default String greet() { return "Loud"; } }
    static class Diamond implements Polite, Loud {
        public String greet() { return Polite.super.greet() + "&" + Loud.super.greet(); }
    }
    interface A1 { default String who() { return "A1"; } }
    interface B1 extends A1 { }
    interface D1 extends A1 { default String who() { return "D1"; } }
    static class C1 implements B1, A1 { }
    static class E1 implements B1, D1 { }
    static class F1 extends C1 implements D1 { }
    static class G1 implements D1 { public String who() { return "G1+" + D1.super.who(); } }
    interface WithStatic { static String hello() { return "WithStatic.hello"; } private String hidden() { return "private-iface"; } default String viaPrivate() { return hidden(); } }
    static class WS implements WithStatic { }
    interface Shape { double area(); default String describe() { return getClass().getSimpleName() + " " + area(); } }
    static abstract class AbstractShape implements Shape { public String toString() { return "Shape:" + describe(); } }
    static class Sq extends AbstractShape { double s; Sq(double s) { this.s = s; } public double area() { return s * s; } }
    static class Circle extends AbstractShape { public double area() { return 3; } public String describe() { return "round"; } }

    static String f(int x) { return "int"; }
    static String f(long x) { return "long"; }
    static String f(Integer x) { return "Integer"; }
    static String f(Object x) { return "Object"; }
    static String f(int... x) { return "int..." + x.length; }
    static String g(long x) { return "g long"; }
    static String g(Integer x) { return "g Integer"; }
    static String h(Object o) { return "h Object"; }
    static String h(String s) { return "h String"; }
    static String k(double d) { return "k double"; }
    static String k(Object... os) { return "k Object..." + (os == null ? "null" : os.length); }
    static String v(String fmt, Object... a) { return "v " + fmt + " " + (a == null ? "null-array" : a.length); }
    static String w(char c) { return "w char"; }
    static String w(int i) { return "w int"; }
    static String bx(Object o) { return "bx " + o.getClass().getSimpleName(); }
    static String lst(List<?> l) { return "List"; }
    static String lst(Collection<?> c) { return "Collection"; }

    static class Cat { }
    static class Dog { }

    public static void main(String[] args) {
        Derived d = new Derived();
        p("init order", log);
        log.setLength(0);
        new Deeper();
        p("init order deeper", log);
        log.setLength(0);
        Base b = d;
        p("virtual", b.who() + " | " + new Deeper().who() + " | " + b);
        log.setLength(0);
        p("field hiding", b.name + " " + d.name + " " + ((Base) d).name + " " + b.sname + " " + d.sname);
        p("static hiding", Base.sm() + " " + Derived.sm() + " " + callSm(b) + " " + callSm(d));
        p("private", b.callPriv() + " " + d.callPriv());
        p("diamond", new Diamond().greet());
        p("most specific default", new C1().who() + " " + new E1().who() + " " + new F1().who() + " " + new G1().who());
        p("iface static/private", WithStatic.hello() + " " + new WS().viaPrivate());
        List<Shape> shapes = List.of(new Sq(2), new Circle());
        StringBuilder sb = new StringBuilder();
        for (Shape s : shapes) sb.append(s.describe()).append(" / ").append(s).append(" ; ");
        p("interface dispatch", sb);
        byte by = 1; short sh = 2; char ch = 'c'; long lg = 3; float fl = 4f; double db = 5;
        p("overload", f(by) + " " + f(sh) + " " + f(ch) + " " + f(lg) + " " + f(Integer.valueOf(1)) + " " + f(fl) + " " + f(db) + " " + f() + " " + f(1, 2) + " " + f(new int[]{1, 2, 3}) + " " + f("s"));
        p("overload2", g(1) + " " + h(null) + " " + h((Object) "s") + " " + h("s") + " " + k(1) + " " + k(1, 2) + " " + k() + " " + k((Object[]) null) + " " + k((Object) null));
        p("varargs", v("a") + " | " + v("a", 1, "b") + " | " + v("a", (Object[]) null) + " | " + v("a", (Object) null) + " | " + v("a", new Object[]{1, 2}) + " | " + v("a", (Object) new Object[]{1, 2}));
        p("char/int", w('x') + " " + w(120) + " " + w((char) 120));
        p("boxing target", bx(1) + " " + bx(1L) + " " + bx('c') + " " + bx(1.5f) + " " + bx((short) 1) + " " + bx(true));
        p("generic overload", lst(new ArrayList<String>()) + " " + lst(new HashSet<String>()));

        Object o1 = new Object(), o2 = new Object();
        p("identity", (o1 == o1) + " " + (o1 == o2) + " " + o1.equals(o2) + " " + (d == b));
        String s1 = "hello", s2 = "hel" + "lo", s3 = new String("hello"), part = "hel";
        String s4 = part + "lo";
        p("string identity", (s1 == s2) + " " + (s1 == s3) + " " + (s1 == s4) + " " + (s1 == s4.intern()) + " " + s1.equals(s3));

        Object ia = new int[3], sa = new String[2], oa = new Object[1], ia2 = new int[2][2], na = new Integer[1][1];
        p("instanceof arrays", (ia instanceof int[]) + " " + (ia instanceof Object[]) + " " + (sa instanceof Object[]) + " " + (sa instanceof String[]) + " " + (oa instanceof String[]) + " " + (ia2 instanceof Object[]) + " " + (ia2 instanceof int[][]) + " " + (na instanceof Number[][]) + " " + (na instanceof Object[][]) + " " + (na instanceof Comparable[][]));
        p("instanceof iface", (ia instanceof Cloneable) + " " + (ia instanceof Serializable) + " " + (sa instanceof Cloneable) + " " + ("s" instanceof CharSequence) + " " + ("s" instanceof Comparable) + " " + (d instanceof Cloneable) + " " + (new Sq(1) instanceof Shape) + " " + (null instanceof Object));
        Object nul = null;
        p("checkcast null", (String) nul + " " + (int[]) nul);
        Object[] objs = new String[]{"a"};
        p("covariant arr", ((String[]) objs)[0] + " " + objs.getClass().getSimpleName());
        cce("String->Integer", () -> { Object o = "s"; Integer i = (Integer) o; });
        cce("Integer->String", () -> { Object o = 1; String s = (String) o; });
        cce("Cat->Dog", () -> { Object o = new Cat(); Dog x = (Dog) o; });
        cce("String->Cat", () -> { Object o = "s"; Cat x = (Cat) o; });
        cce("Cat->String", () -> { Object o = new Cat(); String x = (String) o; });
        cce("int[]->Object[]", () -> { Object o = new int[1]; Object[] x = (Object[]) o; });
        cce("Object[]->String[]", () -> { Object o = new Object[1]; String[] x = (String[]) o; });
        cce("Cat[]->Dog[]", () -> { Object o = new Cat[1]; Dog[] x = (Dog[]) o; });
        cce("Cat->Runnable", () -> { Object o = new Cat(); Runnable x = (Runnable) o; });
        cce("Cat->Comparable", () -> { Object o = new Cat(); Comparable<?> x = (Comparable<?>) o; });
        cce("int[][]->long[][]", () -> { Object o = new int[1][1]; long[][] x = (long[][]) o; });
        cce("ArrayList->LinkedList", () -> { Object o = new ArrayList<String>(); LinkedList<?> x = (LinkedList<?>) o; });
        cce("Integer->Long via generic", () -> { List raw = new ArrayList(); raw.add(1); List<Long> ll = raw; Long x = ll.get(0); });
        cce("Class.cast", () -> Integer.class.cast("str"));
    }

    static String callSm(Base b) { return b.sm(); }

    static void cce(String label, Runnable r) {
        try {
            r.run();
            p("CCE " + label, "no exception");
        } catch (ClassCastException e) {
            p("CCE " + label, e.getMessage());
        }
    }
}
