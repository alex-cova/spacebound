// More initialization rules (JLS 12.4.1): a static field or static method named through a
// subclass or an implementing class initializes only the declaring class/interface;
// multianewarray checks every dimension before allocating (new int[0][-1] throws);
// enum switch maps; a lambda in <clinit>; initialization of the main class itself.
public class InitOrder2 {
    static { System.out.println("InitOrder2.<clinit>"); }
    static int mark(String s) { System.out.println("  " + s); return s.length(); }
    public static void main(String[] args) {
        System.out.println("1 interface field through implementing class");
        System.out.println("  " + ImplA.F);
        System.out.println("2 superclass static method through subclass");
        System.out.println("  " + SubM.who());
        System.out.println("3 superclass static field write through subclass");
        SubM.counter = 5;
        System.out.println("  " + SuperM.counter);
        System.out.println("4 now use the subclass");
        System.out.println("  " + SubM.own);
        System.out.println("5 multianewarray dims");
        try { int[][] a = new int[0][-1]; System.out.println("  no exception " + a.length); } catch (NegativeArraySizeException e) { System.out.println("  " + e); }
        try { int[][][] a = new int[2][0][-3]; System.out.println("  no exception " + a.length); } catch (NegativeArraySizeException e) { System.out.println("  " + e); }
        try { Object[][] a = new Object[-1][0]; System.out.println("  no exception " + a.length); } catch (NegativeArraySizeException e) { System.out.println("  " + e); }
        int[][] ok = new int[3][0];
        System.out.println("  " + ok.length + " " + ok[2].length);
        System.out.println("6 lambda in clinit");
        System.out.println("  " + WithLambda.F.applyAsInt(20));
        System.out.println("7 static nested enum used in switch");
        switch (Mode.B) { case A -> System.out.println("  A"); case B -> System.out.println("  B"); }
        System.out.println("8 interface default method class init via super call");
        System.out.println("  " + new Child().hello());
        System.out.println("9 constant from interface with non-constant sibling");
        System.out.println("  " + Mixed.CONST + " " + Mixed.TEXT);
        System.out.println("  " + Mixed.NONCONST);
        System.out.println("end");
    }
}
interface IfA { int F = InitOrder2.mark("IfA.<clinit>"); }
class ImplA implements IfA { static { InitOrder2.mark("ImplA.<clinit> (should not run)"); } }
class SuperM { static int counter; static { InitOrder2.mark("SuperM.<clinit>"); } static String who() { return "SuperM.who"; } }
class SubM extends SuperM { static int own = InitOrder2.mark("SubM.<clinit>"); }
class WithLambda {
    static final java.util.function.IntUnaryOperator F;
    static { InitOrder2.mark("WithLambda.<clinit>"); int k = 3; F = x -> x * k + 1; }
}
enum Mode { A, B; static { InitOrder2.mark("Mode.<clinit>"); } }
interface Hello { int H = InitOrder2.mark("Hello.<clinit>"); default String hello() { return "hello"; } }
class Parent implements Hello { static { InitOrder2.mark("Parent.<clinit>"); } }
class Child extends Parent { static { InitOrder2.mark("Child.<clinit>"); } public String hello() { return "child+" + super.hello(); } }
interface Mixed { int CONST = 7; String TEXT = "text"; Object NONCONST = InitOrder2.mark("Mixed.<clinit>"); }
