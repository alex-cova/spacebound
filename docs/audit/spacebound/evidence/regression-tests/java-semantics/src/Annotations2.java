// sb-flags: --reflection=full
// Runtime annotations: every element type including enum, class, nested annotation
// and arrays, defaults, repeatable containers, parameter, constructor, field and
// record-component annotations, equals/hashCode per the Annotation contract, and
// toString in the JDK 21 format.
import java.lang.annotation.*;
import java.lang.reflect.*;
import java.util.*;

public class Annotations2 {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    enum Color { RED, GREEN }
    @Retention(RetentionPolicy.RUNTIME) @interface Inner { String name(); int[] ids() default {1, 2}; }
    @Retention(RetentionPolicy.RUNTIME) @interface All {
        byte b() default 1; short s() default 2; char c() default 'c'; int i() default 3; long j() default 4L;
        float f() default 1.5f; double d() default -0.0; boolean z() default true;
        String str() default "x\"y\\z\n"; Class<?> type() default void.class; Color color() default Color.RED;
        Inner inner() default @Inner(name = "dflt");
        int[] ia() default {}; Color[] colors() default {Color.GREEN, Color.RED}; Class<?>[] types() default {int[].class, Map.Entry.class};
        String[] strs() default {"a", ""}; Inner[] inners() default {};
        float nan() default Float.NaN; double inf() default Double.NEGATIVE_INFINITY; long min() default Long.MIN_VALUE; char quote() default '\'';
    }
    @Retention(RetentionPolicy.RUNTIME) @Repeatable(Tags.class) @interface Tag { String value(); }
    @Retention(RetentionPolicy.RUNTIME) @interface Tags { Tag[] value(); }
    @Retention(RetentionPolicy.RUNTIME) @interface P { String value(); }

    @All static class Defaults { }
    @All(b = -5, s = -6, c = '\u0007', i = Integer.MIN_VALUE, j = 1L << 62, f = 3.14f, d = 1e300, z = false, str = "é€", type = String[][].class,
            color = Color.GREEN, inner = @Inner(name = "n", ids = {}), ia = {4, 5}, inners = {@Inner(name = "a"), @Inner(name = "b", ids = 9)})
    static class Explicit { }
    @Tag("one") @Tag("two") static class Tagged { }
    static class Members {
        @P("ctor") Members(@P("first") int a, String b) { }
        @P("field") int f;
        @P("method") void m(@P("x") int x, @P("y") String y, long z) { }
        @Deprecated(since = "9", forRemoval = true) void old() { }
    }
    record R(@P("component") int v) { }

    // The Annotation.hashCode contract; identity hashes of classes and enums make the
    // number itself differ between runtimes.
    static int contractHash(Annotation a) throws Exception {
        int h = 0;
        for (Method m : a.annotationType().getDeclaredMethods()) {
            Object v = m.invoke(a);
            int vh = switch (v) {
                case byte[] x -> Arrays.hashCode(x);
                case int[] x -> Arrays.hashCode(x);
                case Object[] x -> Arrays.hashCode(x);
                default -> v.hashCode();
            };
            h += (127 * m.getName().hashCode()) ^ vh;
        }
        return h;
    }

    // getDeclaredMethods order, and so the member order of toString, varies between
    // JVM runs: compare the members sorted.
    static String members(String s) {
        int open = s.indexOf('(');
        if (open < 0) return s;
        List<String> parts = new ArrayList<>();
        int depth = 0, start = open + 1;
        boolean quoted = false;
        for (int i = open + 1; i < s.length() - 1; i++) {
            char c = s.charAt(i);
            if (quoted) { if (c == '\\') i++; else if (c == '"' || c == '\'') quoted = false; continue; }
            if (c == '"' || c == '\'') quoted = true;
            else if (c == '(' || c == '{') depth++;
            else if (c == ')' || c == '}') depth--;
            else if (c == ',' && depth == 0) { parts.add(s.substring(start, i).trim()); start = i + 1; }
        }
        parts.add(s.substring(start, s.length() - 1).trim());
        parts.replaceAll(x -> x.indexOf("=@") >= 0 ? x.substring(0, x.indexOf('=') + 1) + members(x.substring(x.indexOf('=') + 1)) : x);
        Collections.sort(parts);
        return s.substring(0, open + 1) + String.join(", ", parts) + ")";
    }

    public static void main(String[] args) throws Exception {
        All d = Defaults.class.getAnnotation(All.class);
        All e = Explicit.class.getAnnotation(All.class);
        for (All a : new All[]{d, e}) {
            p("values", a.b() + " " + a.s() + " " + (int) a.c() + " " + a.i() + " " + a.j() + " " + a.f() + " " + a.d() + " " + a.z() + " " + a.str().length() + " " + a.type().getTypeName() + " " + a.color() + " " + a.inner().name() + Arrays.toString(a.inner().ids()) + " " + Arrays.toString(a.ia()) + " " + Arrays.toString(a.colors()) + " " + Arrays.toString(Arrays.stream(a.types()).map(Class::getTypeName).toArray()) + " " + Arrays.toString(a.strs()) + " " + a.inners().length + " " + a.nan() + " " + a.inf() + " " + a.min() + " " + (int) a.quote());
            p("toString", members(a.toString()));
            p("hashCode follows the contract", a.hashCode() == contractHash(a));
        }
        p("equals", d.equals(Defaults.class.getAnnotation(All.class)) + " " + d.equals(e) + " " + d.equals(null) + " " + d.annotationType().getSimpleName());
        p("inner equals", d.inner().equals(e.inners().length > 0 ? e.inner() : null) + " " + e.inners()[0].equals(e.inners()[0]) + " " + e.inners()[0].hashCode());
        All same = Explicit.class.getAnnotation(All.class);
        p("array copy", (same.ia() != same.ia()) + " " + (same.colors()[0] == Color.GREEN && same.ia()[0] == 4));
        same.colors()[0] = Color.RED;
        p("mutation invisible", same.colors()[0]);
        for (Method m : Arrays.stream(All.class.getDeclaredMethods()).sorted(Comparator.comparing(Method::getName)).toList()) {
            if (m.getName().equals("str") || m.getName().equals("color") || m.getName().equals("types") || m.getName().equals("inner")) {
                Object def = m.getDefaultValue();
                p("default " + m.getName(), def instanceof Object[] o ? Arrays.toString(o) : def.toString());
            }
        }
        try { p("repeatable", Arrays.toString(Tagged.class.getAnnotationsByType(Tag.class)) + " " + Tagged.class.getAnnotation(Tag.class) + " " + Tagged.class.getAnnotation(Tags.class).value().length); }
        catch (java.lang.annotation.AnnotationFormatError err) { p("repeatable", "AnnotationFormatError"); }
        Constructor<?> k = Members.class.getDeclaredConstructor(int.class, String.class);
        p("ctor", k.getAnnotation(P.class) + " " + Arrays.deepToString(k.getParameterAnnotations()));
        p("field", Members.class.getDeclaredField("f").getAnnotation(P.class));
        Method m = Members.class.getDeclaredMethod("m", int.class, String.class, long.class);
        p("method params", Arrays.deepToString(m.getParameterAnnotations()) + " " + m.getParameters().length + " " + m.getParameters()[1].getAnnotation(P.class).value());
        p("deprecated", Members.class.getDeclaredMethod("old").getAnnotation(Deprecated.class));
        p("record component", R.class.getRecordComponents()[0].getAccessor().getAnnotation(P.class) + " " + R.class.getDeclaredField("v").getAnnotation(P.class) + " " + R.class.getDeclaredConstructors()[0].getParameterAnnotations()[0].length);
    }
}
