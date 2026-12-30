// sb-flags: --reflection=full
// Reflection metadata: bridge and synthetic members, generic signatures, type
// variables, record components, permitted subclasses, nests, enclosing methods,
// modifiers, array and primitive Class.forName, reflective array creation, and
// Field/Method access with wrong argument types.
import java.lang.reflect.*;
import java.util.*;
import java.util.function.*;

public class ReflectMeta {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    static abstract class Base<T> { abstract T make(); T self(T t) { return t; } }
    static class Strings extends Base<String> implements Comparable<Strings>, Supplier<List<Map<String, int[]>>> {
        @Override String make() { return "made"; }
        @Override public int compareTo(Strings o) { return 0; }
        @Override public List<Map<String, int[]>> get() { return null; }
        public <E extends Number> E pick(List<? super E> l, E[] es) { return es[0]; }
        public Map<String, ? extends Number> field;
        private int hidden;
    }
    sealed interface Shape permits Circle, Square { }
    record Circle(double radius, List<String> tags) implements Shape { }
    static final class Square implements Shape { }
    enum E { A, B }

    static List<String> sorted(Stream x) { return null; }
    interface Stream { }

    static String methods(Class<?> c) {
        List<String> out = new ArrayList<>();
        for (Method m : c.getDeclaredMethods()) {
            out.add(m.getReturnType().getSimpleName() + " " + m.getName() + Arrays.toString(Arrays.stream(m.getParameterTypes()).map(Class::getSimpleName).toArray())
                    + (m.isBridge() ? " bridge" : "") + (m.isSynthetic() ? " synthetic" : "") + " " + Modifier.toString(m.getModifiers()));
        }
        Collections.sort(out);
        return out.toString();
    }

    public static void main(String[] args) throws Exception {
        p("Strings methods", methods(Strings.class));
        p("generic superclass", Strings.class.getGenericSuperclass());
        p("generic interfaces", Arrays.toString(Strings.class.getGenericInterfaces()));
        ParameterizedType pt = (ParameterizedType) Strings.class.getGenericSuperclass();
        p("type argument", pt.getActualTypeArguments()[0] + " raw " + pt.getRawType() + " owner " + pt.getOwnerType());
        p("type parameters", Arrays.toString(Base.class.getTypeParameters()) + " " + Base.class.getTypeParameters()[0].getBounds()[0]);
        Method pick = Strings.class.getDeclaredMethod("pick", List.class, Number[].class);
        p("generic params", Arrays.toString(pick.getGenericParameterTypes()));
        p("generic return", pick.getGenericReturnType() + " " + Arrays.toString(pick.getTypeParameters()));
        p("generic field", Strings.class.getDeclaredField("field").getGenericType());
        p("toGenericString", pick.toGenericString());
        p("field toString", Strings.class.getDeclaredField("hidden"));
        p("record", Circle.class.isRecord() + " " + Arrays.toString(Arrays.stream(Circle.class.getRecordComponents()).map(r -> r.getName() + ":" + r.getGenericType().getTypeName()).toArray()));
        p("record accessor", Circle.class.getRecordComponents()[0].getAccessor().invoke(new Circle(2.5, List.of())));
        p("sealed", Shape.class.isSealed() + " " + Arrays.toString(Arrays.stream(Shape.class.getPermittedSubclasses()).map(Class::getSimpleName).toArray()));
        p("nest", Circle.class.getNestHost().getSimpleName() + " " + (ReflectMeta.class.getNestMembers().length > 5) + " " + Circle.class.isNestmateOf(Square.class));
        class Local { }
        Object anon = new Object() { };
        p("enclosing method", Local.class.getEnclosingMethod().getName() + " " + anon.getClass().getEnclosingMethod().getName() + " " + anon.getClass().getEnclosingClass().getSimpleName());
        Runnable lambdaHolder = () -> { };
        p("lambda class", lambdaHolder.getClass().isSynthetic() + " " + lambdaHolder.getClass().isHidden() + " " + lambdaHolder.getClass().getSimpleName().contains("Lambda"));
        p("forName arrays", Class.forName("[I").getSimpleName() + " " + Class.forName("[[Ljava.lang.String;").getSimpleName() + " " + Class.forName("[LReflectMeta$E;").getComponentType().getSimpleName());
        for (String n : new String[]{"int", "I", "java/lang/String", "java.lang.string"}) {
            try { p("forName " + n, Class.forName(n).getName()); } catch (ClassNotFoundException e) { p("forName " + n, "CNFE " + e.getMessage()); }
        }
        p("enum", E.class.getEnumConstants().length + " " + E.class.getDeclaredField("A").isEnumConstant() + " " + Arrays.toString(Arrays.stream(E.class.getDeclaredMethods()).map(Method::getName).sorted().toArray()));
        p("Modifier.toString", Modifier.toString(Strings.class.getDeclaredField("field").getModifiers()) + "|" + Modifier.toString(E.class.getModifiers()));
        Object matrix = Array.newInstance(double.class, 2, 3);
        Array.setDouble(Array.get(matrix, 1), 2, 4.5);
        p("reflective matrix", Arrays.deepToString((double[][]) matrix));
        try { Array.setInt(matrix, 0, 1); } catch (IllegalArgumentException e) { p("setInt on double[][]", "IAE"); }
        try { Array.newInstance(void.class, 1); } catch (IllegalArgumentException e) { p("void array", "IAE"); }
        try { Array.newInstance(int.class, -1); } catch (NegativeArraySizeException e) { p("negative array", "NASE " + e.getMessage()); }
        Method make = Base.class.getDeclaredMethod("make");
        p("abstract invoke dispatch", make.invoke(new Strings()));
        Method self = Base.class.getDeclaredMethod("self", Object.class);
        p("erased invoke", self.invoke(new Strings(), "s"));
        try { Strings.class.getDeclaredMethod("compareTo", Object.class).invoke(new Strings(), "wrong"); }
        catch (InvocationTargetException e) { p("bridge invoke wrong type", e.getCause().getClass().getSimpleName()); }
        p("getMethod prefers non-bridge", Strings.class.getMethod("make".equals("x") ? "x" : "get").getReturnType().getSimpleName());
        p("Class.cast", Number.class.cast(3).getClass().getSimpleName());
        try { String.class.cast(3); } catch (ClassCastException e) { p("cast CCE", e.getMessage()); }
        p("asSubclass", Integer.class.asSubclass(Number.class).getSimpleName());
        p("descriptorString", Strings.class.descriptorString() + " " + int[].class.descriptorString());
        p("simple names", new ArrayList<Map.Entry<String, E>>().getClass().getSimpleName() + " " + Map.Entry.class.getCanonicalName() + " " + E.A.getClass().getName());
    }
}
