// Class initialization (JLS 12.4 / JVMS 5.5): order across superclasses and
// superinterfaces (only interfaces that declare default methods are initialized with an
// implementing class), exactly-once, recursive initialization, and what does and does
// not trigger initialization: compile-time constants, array creation, class literals,
// Class.forName with initialize=false/true, a superclass field named through a subclass,
// interface constant fields, static calls, instance creation, enum constants, and the
// order of argument evaluation relative to initialization at invokestatic/new/putstatic.
public class InitOrder {
    static void log(String s) { System.out.println("  " + s); }
    static int mark(String s) { log(s); return s.length(); }
    static int side(String s) { log("side effect " + s); return 1; }

    public static void main(String[] args) throws Exception {
        System.out.println("1 new Sub");
        new Sub();
        System.out.println("2 new Sub again");
        new Sub();
        System.out.println("3 interface without defaults, its field");
        System.out.println("  X=" + IfaceNoDefault.X);
        System.out.println("4 constants");
        System.out.println("  " + Konst.VALUE + " " + Konst.NAME + " " + Konst.LONGV);
        System.out.println("5 non-constant static final");
        System.out.println("  " + Konst.BOXED);
        System.out.println("6 array creation, class literal");
        Lazy[] arr = new Lazy[3];
        Lazy[][] arr2 = new Lazy[2][2];
        Class<?> c = Lazy.class;
        System.out.println("  " + arr.length + " " + arr2.length + " " + c.getName() + " " + Lazy[].class.getName());
        System.out.println("7 Class.forName initialize=false");
        Class<?> c2 = Class.forName("Lazy2", false, InitOrder.class.getClassLoader());
        System.out.println("  got " + c2.getName());
        System.out.println("8 Class.forName (Lazy3 is also named by a class literal at the end)");
        Class<?> c3 = Class.forName("Lazy3");
        System.out.println("  got " + c3.getName());
        System.out.println("9 first use of Lazy2 after forName(false)");
        System.out.println("  " + Lazy2.v);
        System.out.println("10 superclass field through subclass");
        System.out.println("  " + SubS.superField);
        System.out.println("11 now subclass field");
        System.out.println("  " + SubS.subField);
        System.out.println("12 recursive init");
        System.out.println("  RA.a=" + RA.a + " RB.b=" + RB.b + " RB.seenA=" + RB.seenA);
        System.out.println("13 static call: args first, then <clinit>");
        int r = Foo.bar(side("arg of Foo.bar"));
        System.out.println("  r=" + r);
        System.out.println("14 new: <clinit> before constructor args");
        new NewTarget(side("arg of new NewTarget"));
        System.out.println("15 putstatic: value first, then <clinit>");
        PutTarget.f = side("value for PutTarget.f");
        System.out.println("  f=" + PutTarget.f);
        System.out.println("16 compound static: getstatic first");
        GetTarget.g += side("value for GetTarget.g");
        System.out.println("  g=" + GetTarget.g);
        System.out.println("17 enum");
        System.out.println("  " + Planet.MARS + " " + Planet.values().length);
        System.out.println("18 interface static method");
        System.out.println("  " + IfaceStatic.call());
        System.out.println("19 static nested class of a class being used");
        System.out.println("  " + Outer.Inner.V);
        System.out.println("20 instance method on null receiver of uninitialized class");
        try { NullTarget t = null; t.m(); } catch (NullPointerException e) { System.out.println("  NPE"); }
        System.out.println("  NullTarget.k=" + NullTarget.k);
        System.out.println("21 Class.forName with init, then field");
        System.out.println("  " + Class.forName("Lazy4").getSimpleName() + " " + Lazy4.v);
        System.out.println("22 interface default method invoked through class");
        new ImplOnlyDefault().d();
        System.out.println("23 sub-interface of a default-method interface");
        System.out.println("  " + SubIface.Z);
        System.out.println("end " + (c3 == Lazy3.class));
    }
}

interface IfaceNoDefault { int X = InitOrder.mark("IfaceNoDefault.X init"); void m(); }
interface IfaceDefault { int Y = InitOrder.mark("IfaceDefault.Y init"); default void d() { } }
interface IfaceDefault2 extends IfaceDefault { int Y2 = InitOrder.mark("IfaceDefault2.Y2 init"); }
class Super implements IfaceNoDefault {
    static { InitOrder.log("Super.<clinit>"); }
    int f = InitOrder.mark("Super instance field");
    Super() { InitOrder.log("Super()"); }
    public void m() { }
}
class Sub extends Super implements IfaceDefault2 {
    static { InitOrder.log("Sub.<clinit>"); }
    Sub() { InitOrder.log("Sub()"); }
}
class Konst {
    static { InitOrder.log("Konst.<clinit>"); }
    static final int VALUE = 5;
    static final String NAME = "konst";
    static final long LONGV = 1L << 40;
    static final Integer BOXED = 7;
}
class Lazy { static { InitOrder.log("Lazy.<clinit> (should not run)"); } }
class Lazy2 { static int v = InitOrder.mark("Lazy2.<clinit>"); }
class Lazy3 { static { InitOrder.log("Lazy3.<clinit>"); } }
class Lazy4 { static int v = InitOrder.mark("Lazy4.<clinit>"); }
class SuperS { static int superField = InitOrder.mark("SuperS.<clinit>"); }
class SubS extends SuperS { static int subField = InitOrder.mark("SubS.<clinit>"); }
class RA {
    static int a = init();
    static int init() { InitOrder.log("RA.<clinit> start"); int v = RB.b + 1; InitOrder.log("RA.<clinit> end, RB.b=" + RB.b); return v; }
}
class RB {
    static int seenA;
    static int b = init();
    static int init() { InitOrder.log("RB.<clinit> start, RA.a=" + RA.a); seenA = RA.a; return 10; }
}
class Foo {
    static { InitOrder.log("Foo.<clinit>"); }
    static int bar(int x) { InitOrder.log("Foo.bar"); return x + 1; }
}
class NewTarget {
    static { InitOrder.log("NewTarget.<clinit>"); }
    NewTarget(int x) { InitOrder.log("NewTarget(int)"); }
}
class PutTarget { static int f; static { InitOrder.log("PutTarget.<clinit>"); } }
class GetTarget { static int g = 5; static { InitOrder.log("GetTarget.<clinit>"); } }
enum Planet {
    MERCURY, MARS;
    static { InitOrder.log("Planet.<clinit> tail"); }
    Planet() { InitOrder.log("Planet(" + name() + ")"); }
}
interface IfaceStatic { int Q = InitOrder.mark("IfaceStatic.<clinit>"); static String call() { return "IfaceStatic.call"; } }
class Outer {
    static { InitOrder.log("Outer.<clinit> (should not run)"); }
    static class Inner { static final Object V = InitOrder.mark("Outer.Inner.<clinit>"); }
}
class NullTarget { static int k = InitOrder.mark("NullTarget.<clinit>"); void m() { } }
interface OnlyDefault { int W = InitOrder.mark("OnlyDefault.<clinit>"); default void d() { InitOrder.log("OnlyDefault.d"); } }
class ImplOnlyDefault implements OnlyDefault { static { InitOrder.log("ImplOnlyDefault.<clinit>"); } }
interface SubIface extends IfaceDefault { int Z = InitOrder.mark("SubIface.<clinit>"); }
