import java.util.ArrayList;
import java.util.List;

/** When classes and interfaces are initialized, and what a failure leaves behind. */
public class Startup {
    static final List<String> log = new ArrayList<>();
    static int note(String s) { log.add(s); return log.size(); }
    static void flush(String name) { System.out.println(name + ": " + log); log.clear(); }

    static class Parent { static int p = note("Parent"); static final int CONSTANT = 7; static final String TEXT = "text"; static final Integer BOXED = 8; static void call() { } int f = note("Parent.f"); }
    static class Child extends Parent { static { note("Child"); } static int c = 1; { note("Child.block"); } Child() { note("Child.new"); } }
    interface Quiet { int Q = note("Quiet"); }
    interface Talking { int T = note("Talking"); default void talk() { } }
    interface More extends Talking { int M = note("More"); }
    static class Uses implements Quiet, More { static { note("Uses"); } }
    static class UsesStatic implements Quiet { static { note("UsesStatic"); } static void go() { } }
    static class First { static int a = Second.b + 1; static { note("First " + a); } }
    static class Second { static int b = First.a + 10; static { note("Second " + b); } }
    static class Bad { static int x; static { note("Bad"); if (log != null) throw new IllegalStateException("bad start"); } static void go() { } }
    static class BadError { static { note("BadError"); fail(); } static void fail() { throw new AssertionError("an error"); } }
    static class BadChild extends Bad { static { note("BadChild"); } }
    static class Order { static int early = value(); static int later = 5; static final int fixed = 6; static int value() { return later * 10 + fixed; } }
    static class Array { static { note("Array"); } }
    enum Level { LOW, HIGH; static { note("Level " + values().length); } Level() { count(); } static void count() { } }
    static class Named { static { note("Named"); } }
    static class Lazy { static class Holder { static final Object VALUE = new Object[] {note("Holder")}; } static Object get() { return Holder.VALUE; } }

    static void attempt(Runnable r) {
        try { r.run(); note("fine"); } catch (Throwable t) { note(t + (t.getCause() == null ? "" : " / " + t.getCause())); }
    }

    public static void main(String[] args) throws Exception {
        note(Parent.CONSTANT + Parent.TEXT + Child.CONSTANT); flush("constants");
        Array[] none = new Array[2]; note("" + none.length + Array.class.getSimpleName() + (none[0] instanceof Array)); flush("arrays");
        Parent.call(); flush("static method"); note("" + Child.p); flush("inherited field"); note("" + Child.c); flush("own field"); new Child(); flush("object"); note("" + Child.BOXED); flush("boxed");
        new Uses(); flush("interfaces"); UsesStatic.go(); flush("interface without default"); note("" + Uses.Q); flush("interface field");
        note("" + First.a + Second.b); flush("circle"); note(Order.early + " " + Order.later); flush("order");
        attempt(Bad::go); attempt(Bad::go); attempt(() -> new BadChild()); attempt(() -> Bad.x++); attempt(BadError::new); attempt(BadError::new); flush("failure");
        note(Level.HIGH.name()); flush("enum"); Lazy.get(); Lazy.get(); flush("holder");
        Class<?> c = Named.class; note(c.getName()); flush("class literal"); Class.forName("Startup$Named"); flush("forName"); Class.forName("Startup$Named"); flush("forName again");
        attempt(() -> { try { Class.forName("Startup$Bad"); } catch (ClassNotFoundException e) { note("not found"); } }); attempt(() -> { try { Class.forName("no.Such"); } catch (ClassNotFoundException e) { note(e.toString()); } }); flush("forName failure");
        Thread[] all = new Thread[4]; for (int i = 0; i < 4; i++) { all[i] = new Thread(() -> Slow.value.toString()); all[i].start(); } for (Thread t : all) t.join(); flush("threads");
    }
    static class Slow { static Object value; static { synchronized (log) { note("Slow"); } try { Thread.sleep(30); } catch (InterruptedException e) { } value = "ready"; } }
}
