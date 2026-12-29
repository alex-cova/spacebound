// sb-flags: --reflection=full
// Reflection with --reflection=full: Class.forName (incl. a class only named by a
// string), declared methods/fields/constructors sorted by name, Method.invoke with
// boxing and InvocationTargetException, Field get/set incl. private with
// setAccessible and static fields, Constructor.newInstance, RUNTIME annotations with
// values and defaults, CLASS-retention annotations absent, Modifier, arrays via
// java.lang.reflect.Array, and IllegalAccessException / IllegalArgumentException.
import java.lang.annotation.*;
import java.lang.reflect.*;
import java.util.*;

public class Reflect1 {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }

    @Retention(RetentionPolicy.RUNTIME) @java.lang.annotation.Target({ElementType.TYPE, ElementType.METHOD, ElementType.FIELD})
    @interface Info { String value() default "none"; int level() default 1; String[] tags() default {}; Class<?> type() default Object.class; }
    @Retention(RetentionPolicy.CLASS) @interface Invisible { }
    @Retention(RetentionPolicy.RUNTIME) @Inherited @interface Inh { }

    @Info(value = "target", level = 3, tags = {"a", "b"}, type = String.class) @Invisible @Inh
    public static class Target {
        public int pub = 1;
        private String priv = "secret";
        protected static long counter = 100;
        final double fin = 2.5;
        @Info("field") public String annotated;
        public Target() { }
        private Target(String s) { priv = s; }
        public int add(int a, int b) { return a + b; }
        public static String hello(String who) { return "hello " + who; }
        private String secret() { return "private:" + priv; }
        @Info(level = 9) public void annotatedMethod() { }
        public void fail() { throw new IllegalStateException("from fail"); }
        public long widen(long x) { return x * 2; }
        public String varargs(String... xs) { return String.join(",", xs); }
        @Override public String toString() { return "Target(" + pub + "," + priv + ")"; }
    }
    public static class SubTarget extends Target { public void extra() { } }

    public static void main(String[] args) throws Exception {
        Class<?> c = Class.forName("Reflect1$Target");
        p("forName", c.getName() + " " + (c == Target.class));
        Class<?> onlyByName = Class.forName("Reflect1$OnlyNamed");
        p("forName only by string", onlyByName.getSimpleName() + " " + onlyByName.getDeclaredConstructor().newInstance());
        try { Class.forName("No.Such.Class"); } catch (ClassNotFoundException e) { p("CNFE", e.getMessage()); }
        String[] methods = Arrays.stream(c.getDeclaredMethods()).map(Method::getName).sorted().toArray(String[]::new);
        p("declared methods", Arrays.toString(methods));
        String[] fields = Arrays.stream(c.getDeclaredFields()).map(f -> Modifier.toString(f.getModifiers()) + " " + f.getType().getSimpleName() + " " + f.getName()).sorted().toArray(String[]::new);
        p("declared fields", Arrays.toString(fields));
        p("public methods include inherited", Arrays.stream(SubTarget.class.getMethods()).map(Method::getName).filter(n -> n.equals("add") || n.equals("extra") || n.equals("hashCode")).sorted().toList());
        p("constructors", Arrays.stream(c.getDeclaredConstructors()).map(k -> k.getParameterCount() + ":" + Modifier.toString(k.getModifiers())).sorted().toList());
        Object t = c.getConstructor().newInstance();
        Method add = c.getMethod("add", int.class, int.class);
        p("invoke", add.invoke(t, 2, 3) + " " + add.getReturnType() + " " + Arrays.toString(add.getParameterTypes()));
        p("invoke static", c.getMethod("hello", String.class).invoke(null, "refl"));
        p("invoke widen", c.getMethod("widen", long.class).invoke(t, 21));
        p("invoke varargs", c.getMethod("varargs", String[].class).invoke(t, (Object) new String[]{"x", "y"}));
        try { c.getMethod("fail").invoke(t); } catch (InvocationTargetException e) { p("ITE", e.getCause() + " msg=" + e.getMessage()); }
        try { add.invoke(t, "a", 1); } catch (IllegalArgumentException e) { p("bad arg", e.getClass().getSimpleName()); }
        try { add.invoke(null, 1, 2); } catch (NullPointerException e) { p("null receiver", "NPE"); }
        try { c.getMethod("nope"); } catch (NoSuchMethodException e) { p("NSME", e.getMessage()); }
        Method secret = c.getDeclaredMethod("secret");
        try { secret.invoke(t); p("private invoke without setAccessible", "allowed (nestmate)"); } catch (IllegalAccessException e) { p("private invoke without setAccessible", e.getMessage()); }
        secret.setAccessible(true);
        p("private invoke", secret.invoke(t));
        Field priv = c.getDeclaredField("priv");
        priv.setAccessible(true);
        priv.set(t, "changed");
        p("field set private", priv.get(t) + " " + t);
        Field pub = c.getField("pub");
        pub.setInt(t, 77);
        p("field int", pub.getInt(t) + " " + pub.get(t).getClass().getSimpleName() + " " + t);
        try { pub.set(t, "str"); } catch (IllegalArgumentException e) { p("field set wrong type", e.getClass().getSimpleName()); }
        try { pub.setLong(t, 5L); } catch (IllegalArgumentException e) { p("field setLong on int", e.getClass().getSimpleName()); }
        Field counter = c.getDeclaredField("counter");
        counter.setAccessible(true);
        counter.set(null, 555L);
        p("static field", counter.get(null) + " " + Target.counter + " " + Modifier.toString(counter.getModifiers()));
        Field fin = c.getDeclaredField("fin");
        p("final field", fin.get(t) + " " + Modifier.isFinal(fin.getModifiers()));
        try { fin.set(t, 1.0); } catch (IllegalAccessException e) { p("set final", "IllegalAccessException"); }
        Constructor<?> pc = c.getDeclaredConstructor(String.class);
        pc.setAccessible(true);
        p("private ctor", pc.newInstance("viaCtor"));
        Info info = c.getAnnotation(Info.class);
        p("class annotation", info.value() + " " + info.level() + " " + Arrays.toString(info.tags()) + " " + info.type().getSimpleName() + " " + info.annotationType().getSimpleName());
        p("invisible", c.getAnnotation(Invisible.class) + " " + c.isAnnotationPresent(Invisible.class));
        p("inherited", SubTarget.class.isAnnotationPresent(Inh.class) + " " + SubTarget.class.getAnnotation(Info.class) + " " + SubTarget.class.getDeclaredAnnotations().length);
        Info mi = c.getMethod("annotatedMethod").getAnnotation(Info.class);
        p("method annotation defaults", mi.value() + " " + mi.level() + " " + mi.tags().length);
        Info fi = c.getField("annotated").getAnnotation(Info.class);
        p("field annotation", fi.value() + " " + fi.level());
        p("annotation equals", info.equals(c.getAnnotation(Info.class)) + " " + (info.hashCode() == c.getAnnotation(Info.class).hashCode()));
        Object arr = Array.newInstance(int.class, 3);
        Array.setInt(arr, 1, 9);
        p("Array", Array.getLength(arr) + " " + Array.get(arr, 1) + " " + arr.getClass().getSimpleName() + " " + Array.newInstance(String.class, 2, 2).getClass().getSimpleName());
        try { Array.get(arr, 5); } catch (ArrayIndexOutOfBoundsException e) { p("Array oob", e.getMessage()); }
        p("modifiers", Modifier.toString(c.getModifiers()) + " | " + Modifier.toString(add.getModifiers()) + " | " + Modifier.toString(c.getMethod("hello", String.class).getModifiers()));
        p("getSuperclass/interfaces", SubTarget.class.getSuperclass().getSimpleName() + " " + Arrays.toString(ArrayList.class.getInterfaces().length > 0 ? new int[]{1} : new int[0]));
        p("enum reflection", Arrays.toString(Thread.State.class.getEnumConstants()).length() > 10);
        p("method toString", add.toString() + " | " + c.getMethod("hello", String.class));
        p("isSynthetic/bridge", Arrays.stream(Comparable.class.getMethods()).filter(m -> m.getName().equals("compareTo")).count());
    }
    public static class OnlyNamed { public String toString() { return "OnlyNamed instance"; } }
}
