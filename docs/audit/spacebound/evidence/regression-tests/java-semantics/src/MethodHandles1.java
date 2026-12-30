// sb-flags: --reflection=full
// Method handles and VarHandles: lookup of static, virtual, special, constructor,
// getter/setter and array handles; invoke and invokeExact type checks; asType and
// argument combinators; exceptions thrown through handles; class initialization by
// a static handle; VarHandle atomic operations on fields, statics and arrays.
import java.lang.invoke.*;
import java.util.*;

public class MethodHandles1 {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    static class Target {
        static int counter;
        int value = 5;
        long big = 7;
        String name = "t";
        volatile int vi;
        static String stat(int a, String b) { return b + a; }
        String virt(int x) { return name + ":" + (value + x); }
        private String secret() { return "secret " + value; }
        Target() { }
        Target(int v) { value = v; }
    }
    static class Sub extends Target {
        @Override String virt(int x) { return "Sub " + super.virt(x); }
        static MethodHandle superVirt() throws Exception {
            return MethodHandles.lookup().findSpecial(Target.class, "virt", MethodType.methodType(String.class, int.class), Sub.class);
        }
    }
    static class Lazy { static { System.out.println("  Lazy.<clinit>"); } static int twice(int x) { return 2 * x; } }
    static int sum(int... xs) { int s = 0; for (int x : xs) s += x; return s; }
    static String join(String sep, Object... xs) { StringBuilder sb = new StringBuilder(); for (Object x : xs) sb.append(x).append(sep); return sb.toString(); }
    static boolean isPositive(int x) { return x > 0; }
    static String pos(int x) { return "pos " + x; }
    static String neg(int x) { return "neg " + x; }
    static int thrower(int x) throws Exception { if (x > 0) throw new java.io.IOException("thrown through handle"); return x; }
    static int recover(Exception e, int x) { return x * -1; }
    static String two(String a, String b) { return a + "/" + b; }

    public static void main(String[] args) throws Throwable {
        MethodHandles.Lookup l = MethodHandles.lookup();
        MethodHandle stat = l.findStatic(Target.class, "stat", MethodType.methodType(String.class, int.class, String.class));
        p("static", (String) stat.invokeExact(1, "a"));
        p("static invoke boxed", (String) stat.invoke(Integer.valueOf(2), "b"));
        p("static args", stat.invokeWithArguments(3, "c"));
        try { String s = (String) stat.invokeExact((short) 1, "a"); p("exact short", s); }
        catch (WrongMethodTypeException e) { p("WrongMethodTypeException", "short"); }
        try { Object o = stat.invokeExact(1, "a"); p("exact Object return", o); }
        catch (WrongMethodTypeException e) { p("WrongMethodTypeException", "Object return"); }
        MethodHandle virt = l.findVirtual(Target.class, "virt", MethodType.methodType(String.class, int.class));
        p("virtual dispatch", (String) virt.invoke(new Sub(), 1));
        p("virtual base", (String) virt.invoke(new Target(), 2));
        try { virt.invoke((Target) null, 1); } catch (NullPointerException e) { p("null receiver", "NPE"); }
        p("special", (String) Sub.superVirt().invoke(new Sub(), 3));
        p("private", (String) l.findVirtual(Target.class, "secret", MethodType.methodType(String.class)).invoke(new Target()));
        Target made = (Target) l.findConstructor(Target.class, MethodType.methodType(void.class, int.class)).invoke(42);
        p("constructor", made.value);
        MethodHandle get = l.findGetter(Target.class, "value", int.class);
        MethodHandle set = l.findSetter(Target.class, "big", long.class);
        set.invoke(made, 9);
        p("getter/setter", (int) get.invoke(made) + " " + made.big);
        MethodHandle sget = l.findStaticGetter(Target.class, "counter", int.class);
        l.findStaticSetter(Target.class, "counter", int.class).invoke(11);
        p("static field", (int) sget.invoke());
        p("bindTo", (String) virt.bindTo(new Target(1)).invoke(4));
        p("insertArguments", (String) MethodHandles.insertArguments(stat, 0, 7).invoke("x"));
        p("dropArguments", (String) MethodHandles.dropArguments(stat, 0, String.class).invoke("ignored", 8, "y"));
        p("filterArguments", (String) MethodHandles.filterArguments(stat, 1, l.findVirtual(String.class, "toUpperCase", MethodType.methodType(String.class))).invoke(1, "low"));
        p("filterReturn", (int) MethodHandles.filterReturnValue(stat, l.findVirtual(String.class, "length", MethodType.methodType(int.class))).invoke(100, "abc"));
        p("asType widen", (long) get.asType(MethodType.methodType(long.class, Object.class)).invokeExact((Object) made));
        MethodHandle guard = MethodHandles.guardWithTest(
                l.findStatic(MethodHandles1.class, "isPositive", MethodType.methodType(boolean.class, int.class)),
                l.findStatic(MethodHandles1.class, "pos", MethodType.methodType(String.class, int.class)),
                l.findStatic(MethodHandles1.class, "neg", MethodType.methodType(String.class, int.class)));
        p("guard", (String) guard.invoke(3) + " " + (String) guard.invoke(-3));
        MethodHandle th = l.findStatic(MethodHandles1.class, "thrower", MethodType.methodType(int.class, int.class));
        try { th.invoke(1); } catch (java.io.IOException e) { p("checked through handle", e.getMessage()); }
        MethodHandle caught = MethodHandles.catchException(th, Exception.class, l.findStatic(MethodHandles1.class, "recover", MethodType.methodType(int.class, Exception.class, int.class)));
        p("catchException", (int) caught.invoke(5) + " " + (int) caught.invoke(-5));
        MethodHandle sumH = l.findStatic(MethodHandles1.class, "sum", MethodType.methodType(int.class, int[].class));
        p("varargs collector", (int) sumH.invoke(1, 2, 3, 4));
        p("asSpreader", (String) stat.asSpreader(Object[].class, 2).invoke(new Object[]{5, "sp"}));
        p("asCollector", (int) sumH.asCollector(int[].class, 3).invoke(10, 20, 30));
        MethodHandle joinH = l.findStatic(MethodHandles1.class, "join", MethodType.methodType(String.class, String.class, Object[].class));
        p("join varargs", (String) joinH.invoke(";", "a", 1, 'c', 2.0));
        MethodHandle permuted = MethodHandles.permuteArguments(l.findStatic(MethodHandles1.class, "two", MethodType.methodType(String.class, String.class, String.class)),
                MethodType.methodType(String.class, String.class, String.class), 1, 0);
        p("permute", (String) permuted.invoke("first", "second"));
        MethodHandle ag = MethodHandles.arrayElementGetter(int[].class);
        MethodHandle as = MethodHandles.arrayElementSetter(int[].class);
        int[] arr = new int[3];
        as.invoke(arr, 2, 5);
        p("array handles", (int) ag.invoke(arr, 2) + " " + MethodHandles.arrayLength(int[].class).invoke(arr));
        try { ag.invoke(arr, 3); } catch (ArrayIndexOutOfBoundsException e) { p("array handle oob", "AIOOBE"); }
        p("constant", (String) MethodHandles.constant(String.class, "K").invoke());
        p("identity", (int) MethodHandles.identity(int.class).invoke(77));
        MethodHandle jdk = l.findVirtual(String.class, "concat", MethodType.methodType(String.class, String.class));
        p("jdk method", (String) jdk.invoke("con", "cat"));
        p("Integer::parseInt", (int) l.findStatic(Integer.class, "parseInt", MethodType.methodType(int.class, String.class)).invoke("123"));
        p("MethodType", MethodType.methodType(int.class, String.class, long[].class) + " " + MethodType.methodType(void.class).parameterCount());
        System.out.println("lookup Lazy");
        MethodHandle lazy = l.findStatic(Lazy.class, "twice", MethodType.methodType(int.class, int.class));
        System.out.println("invoke Lazy");
        p("lazy init", (int) lazy.invoke(21));
        try { l.findStatic(Target.class, "nope", MethodType.methodType(void.class)); } catch (NoSuchMethodException e) { p("NoSuchMethodException", "yes"); }

        VarHandle vh = l.findVarHandle(Target.class, "value", int.class);
        Target t = new Target();
        p("vh get", (int) vh.get(t));
        vh.set(t, 6);
        p("vh cas", vh.compareAndSet(t, 6, 8) + " " + vh.compareAndSet(t, 6, 9) + " " + (int) vh.getVolatile(t));
        p("vh getAndAdd", (int) vh.getAndAdd(t, 5) + " " + t.value);
        p("vh getAndSet", (int) vh.getAndSet(t, 1) + " " + t.value);
        p("vh bitwise", (int) vh.getAndBitwiseOr(t, 6) + " " + (int) vh.getAndBitwiseXor(t, 3) + " " + t.value);
        VarHandle sv = l.findStaticVarHandle(Target.class, "counter", int.class);
        sv.setRelease(100);
        p("static vh", (int) sv.getAcquire() + " " + (int) sv.getAndAdd(1) + " " + Target.counter);
        VarHandle av = MethodHandles.arrayElementVarHandle(long[].class);
        long[] la = new long[2];
        p("array vh", av.compareAndSet(la, 1, 0L, 5L) + " " + (long) av.getAndAdd(la, 1, 3L) + " " + la[1]);
        try { p("array vh get", (long) av.get(la, 2)); } catch (ArrayIndexOutOfBoundsException e) { p("array vh oob", "AIOOBE"); }
        sv.getAndAdd(2); av.getAndSet(la, 0, 4L); vh.compareAndExchange(t, 6, 6);
        p("discarded results", Target.counter + " " + la[0]);
        VarHandle rv = l.findVarHandle(Target.class, "name", String.class);
        p("ref vh", rv.compareAndSet(t, t.name, "z") + " " + t.name + " " + rv.getAndSet(t, "w"));
        VarHandle bytes = MethodHandles.byteArrayViewVarHandle(int[].class, java.nio.ByteOrder.BIG_ENDIAN);
        byte[] ba = new byte[8];
        bytes.set(ba, 1, 0x01020304);
        p("byte view", Arrays.toString(ba) + " " + Integer.toHexString((int) bytes.get(ba, 0)));
    }
}
