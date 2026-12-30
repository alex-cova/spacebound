// 600-character names. javac cannot write class files with such names on macOS, so
// run.py compiles this file with the placeholders ZzParam, ZzIface, ZzEnum, ZzConst,
// ZzMethod and ZzField and renames them in the constant pools before building a jar.
import java.lang.annotation.*;
import java.lang.reflect.*;
import java.util.*;

enum ZzEnum { ZzConst, OTHER }
interface ZzIface { default String hello() { return "hello from " + getClass().getSimpleName(); } }
interface ZzOuter extends ZzIface { }
class ZzParam {
    int v = 7;
    static String boom() { throw new IllegalStateException("in a long class"); }
}

public class LongNames {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    static String s(String x) { return x.length() + ":" + (x.length() > 80 ? x.substring(0, 40) + "~" + x.substring(x.length() - 40) : x); }

    @Retention(RetentionPolicy.RUNTIME) @interface Pick { ZzEnum value(); ZzEnum[] all() default {}; Class<?> type(); }

    @Pick(value = ZzEnum.ZzConst, all = {ZzEnum.ZzConst, ZzEnum.OTHER}, type = ZzParam.class)
    public static class Impl implements ZzOuter {
        public int ZzField = 3;
        public int ZzMethod() { return ZzField + 1; }
        public int take(ZzParam p) { return p.v; }
        public ZzParam[] make(ZzParam[][] in) { return in[0]; }
    }

    interface Step { String run() throws Exception; }
    static void step(String name, Step step) {
        try { p(name, step.run()); }
        catch (Exception e) { p(name, e.getClass().getSimpleName() + " " + s(String.valueOf(e.getMessage()))); }
    }

    public static void main(String[] args) throws Exception {
        step("getMethod", () -> {
            Method m = Impl.class.getMethod("take", ZzParam.class);
            p("invoke", m.invoke(new Impl(), new ZzParam()));
            return s(m.getParameterTypes()[0].getName()) + " " + s(m.toString());
        });
        step("getMethod array param", () -> {
            Method arr = Impl.class.getMethod("make", ZzParam[][].class);
            return s(arr.getParameterTypes()[0].getName()) + " " + s(arr.getReturnType().getName());
        });
        step("getDeclaredMethod", () -> s(Impl.class.getDeclaredMethod("take", Class.forName(ZzParam.class.getName())).toString()));
        step("getMethod inherited default", () -> s(Impl.class.getMethod("hello").invoke(new Impl()).toString()));
        step("getMethods has default", () -> Arrays.stream(Impl.class.getMethods()).anyMatch(x -> x.getName().equals("hello")) + "");
        step("getMethod long name", () -> Impl.class.getMethod("ZzMethod").invoke(new Impl()).toString());
        step("getField long name", () -> Impl.class.getField("ZzField").get(new Impl()).toString());
        step("getDeclaredFields", () -> s(Impl.class.getDeclaredFields()[0].getName()));
        step("annotation enum value", () -> {
            Pick a = Impl.class.getAnnotation(Pick.class);
            return s(a.value().name()) + " " + (a.value() == ZzEnum.ZzConst) + " " + s(a.value().getDeclaringClass().getName()) + " " + (ZzEnum.valueOf(a.value().name()) == ZzEnum.ZzConst);
        });
        step("annotation enum array", () -> { ZzEnum[] all = Impl.class.getAnnotation(Pick.class).all(); return all.length + " " + s(all[0].toString()) + " " + all[1]; });
        step("annotation class value", () -> s(Impl.class.getAnnotation(Pick.class).type().getName()));
        step("enum valueOf", () -> (Enum.valueOf(ZzEnum.class, ZzEnum.ZzConst.name()) == ZzEnum.ZzConst) + "");
        p("interfaces", Arrays.stream(Impl.class.getInterfaces()).map(i -> s(i.getName())).toList());
        Object o = new Impl();
        p("instanceof", (o instanceof ZzIface) + " " + ZzIface.class.isAssignableFrom(Impl.class) + " " + ZzIface.class.isInstance(o));
        p("default method", ((ZzIface) o).hello());
        try { Object bad = "text"; p("cast", ((ZzIface) bad).hello()); }
        catch (ClassCastException e) { p("cast message", s(e.getMessage())); }
        try { Impl.class.getMethod("nope", ZzParam.class); }
        catch (NoSuchMethodException e) { p("NoSuchMethodException", s(e.getMessage())); }
        try { Object[] store = new ZzIface[1]; store[0] = "x"; }
        catch (ArrayStoreException e) { p("ArrayStoreException", s(e.getMessage())); }
        try { ZzParam.boom(); }
        catch (IllegalStateException e) {
            StackTraceElement f = e.getStackTrace()[0];
            p("trace frame", s(f.getClassName()) + " " + f.getMethodName() + " " + f.getLineNumber());
        }
        try { Class.forName(ZzParam.class.getName() + "x"); }
        catch (ClassNotFoundException e) { p("ClassNotFoundException", s(e.getMessage())); }
        p("toString prefix", s(new ZzParam().toString().replaceAll("@.*", "")));
        p("simple name", s(ZzParam.class.getSimpleName()));
    }
}
