import java.lang.invoke.MethodHandle;
import java.lang.invoke.MethodHandles;
import java.lang.invoke.MethodType;
import java.lang.reflect.Constructor;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.lang.reflect.Parameter;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.Set;
import java.util.stream.Stream;

/** Calls the methods that classes inherit from the JDK, and describes parameters that the compiler added. */
public class ReflInherited {
    public enum Level { LOW, HIGH { @Override public String toString() { return "high"; } }; Level(String... names) { } Level() { } }
    public static class Problem extends IllegalStateException { public Problem(String text, Throwable cause) { super(text, cause); } }
    public static class Local extends ThreadLocal<String> { @Override protected String initialValue() { return "first"; } }
    public static class Three extends Number {
        public int intValue() { return 3; } public long longValue() { return 3; } public float floatValue() { return 3; } public double doubleValue() { return 3; }
    }
    public record Pair(int a, List<String> b) { }
    public static class Bag extends ArrayList<String> { }
    public interface Shape { }
    public class Inner { public Inner(List<? extends Number> list, final int count) { } }
    public abstract static class Base { public Base() { } }
    public static class Holder { public Holder(Shape shape, int size) { } }

    static final Set<String> CHANGING = Set.of("hashCode", "fillInStackTrace", "getStackTrace", "clone", "printStackTrace", "stream", "parallelStream", "iterator", "listIterator", "spliterator");

    static String text(Object o) { return o instanceof Object[] array ? "array of " + array.length : String.valueOf(o); }

    interface Call { Object call() throws Throwable; }
    static void tried(String name, Call call) {
        try { System.out.println(name + ": " + text(call.call())); }
        catch (InvocationTargetException e) { System.out.println(name + " threw " + e.getCause()); }
        catch (Throwable e) { System.out.println(name + ": " + e); }
    }

    public static void main(String[] args) throws Exception {
        for (Object o : new Object[] {Level.LOW, Level.HIGH, new Problem("bad", new Error("why")), new Local(), new Three(), new Pair(1, List.of("b")), new Bag()}) {
            List<Method> methods = Stream.of(o.getClass().getMethods())
                .filter(m -> m.getParameterCount() == 0 && !Modifier.isStatic(m.getModifiers()) && m.getDeclaringClass() != Object.class && !CHANGING.contains(m.getName()))
                .sorted(Comparator.comparing(Method::toString)).toList();
            for (Method m : methods) tried(m.toString(), () -> m.invoke(o));
        }
        tried("valueOf", () -> Enum.class.getMethod("valueOf", Class.class, String.class).invoke(null, Level.class, "LOW"));
        tried("no value", () -> Enum.class.getMethod("valueOf", Class.class, String.class).invoke(null, Level.class, "MID"));

        for (Class<?> c : new Class<?>[] {Level.class, Inner.class, Pair.class, Holder.class})
            for (Constructor<?> k : Stream.of(c.getDeclaredConstructors()).sorted(Comparator.comparing(Constructor::toString)).toList()) {
                System.out.println(k.toGenericString() + " " + List.of(k.getGenericParameterTypes()));
                for (Parameter p : k.getParameters()) System.out.println("  [" + p + "] " + p.getParameterizedType() + " " + p.isImplicit() + p.isSynthetic() + p.isVarArgs());
            }

        Method size = Bag.class.getMethod("size");
        tried("no object", () -> size.invoke(null));
        size.setAccessible(true);
        tried("no object, accessible", () -> size.invoke(null));
        MethodHandles.Lookup lookup = MethodHandles.lookup();
        MethodHandle holder = lookup.findConstructor(Holder.class, MethodType.methodType(void.class, Shape.class, int.class));
        tried("text as an interface", () -> holder.invokeWithArguments("a", 1));
        tried("text as a number", () -> holder.invokeWithArguments(null, "a"));
        tried("fraction as a whole number", () -> holder.invokeWithArguments(null, 1.5));
        tried("abstract class", () -> lookup.findConstructor(Base.class, MethodType.methodType(void.class)).invoke());
    }
}
