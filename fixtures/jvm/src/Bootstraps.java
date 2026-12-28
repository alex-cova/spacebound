import java.lang.invoke.CallSite;
import java.lang.invoke.ConstantCallSite;
import java.lang.invoke.MethodHandle;
import java.lang.invoke.MethodHandles;
import java.lang.invoke.MethodHandles.Lookup;
import java.lang.invoke.MethodType;
import java.lang.invoke.MutableCallSite;
import java.util.Arrays;
import java.util.function.Supplier;

/** Bootstrap methods for the class that DynamicCode writes. */
public class Bootstraps {
    static int links;
    public int field = 40;

    public Bootstraps() {}

    public Bootstraps(int field) {
        this.field = field;
    }

    public int plus(int more) {
        return field + more;
    }

    public static String twice(String text) {
        return text + text;
    }

    /** Answers what it was linked with. */
    public static CallSite constant(
            Lookup caller, String name, MethodType type, int i, long j, float f, double d, String s, Class<?> c, MethodType t) {
        var text = caller.lookupClass() + " " + name + type + " " + i + " " + j + " " + f + " " + d + " " + s + " " + c + " " + t;
        return new ConstantCallSite(MethodHandles.constant(String.class, text).asType(type));
    }

    /** Calls each handle with the arguments that fit it. */
    public static CallSite handles(Lookup caller, String name, MethodType type, MethodHandle... handles) throws Throwable {
        var text = new StringBuilder();
        for (var handle : handles) {
            Object[] arguments = new Object[handle.type().parameterCount()];
            for (int i = 0; i < arguments.length; i++) {
                var wanted = handle.type().parameterType(i);
                arguments[i] = wanted == int.class ? 2
                        : wanted == String.class ? "ab"
                        : wanted == Supplier.class ? (Supplier<String>) () -> "got"
                        : new Bootstraps(30);
            }
            Object answer = handle.invokeWithArguments(arguments);
            text.append(handle.type()).append('=').append(answer instanceof Bootstraps b ? "new " + b.field : answer).append(' ');
        }
        return new ConstantCallSite(MethodHandles.constant(String.class, text.toString()));
    }

    /** Calls the method of the same name here. */
    public static CallSite named(Lookup caller, String name, MethodType type) throws Exception {
        links++;
        return new ConstantCallSite(MethodHandles.lookup().findStatic(Bootstraps.class, name, type));
    }

    public static double mix(int i, long j, float f, double d, String s, boolean z, char c, byte b, short h) {
        return i + j + f + d + s.length() + (z ? 1 : 0) + c + b + h;
    }

    public static void print(Object value) {
        System.out.println("print " + value);
    }

    public static int links() {
        return links;
    }

    /** A site that counts its first three calls and then stays at one answer. */
    static class Counter extends MutableCallSite {
        private static final MethodHandle COUNT;
        private int calls;

        static {
            try {
                COUNT = MethodHandles.lookup().findVirtual(Counter.class, "count", MethodType.methodType(int.class));
            } catch (ReflectiveOperationException e) {
                throw new ExceptionInInitializerError(e);
            }
        }

        Counter(MethodType type) {
            super(type);
            setTarget(COUNT.bindTo(this));
        }

        int count() {
            if (++calls == 3) {
                setTarget(MethodHandles.constant(int.class, -1));
            }
            return calls;
        }
    }

    public static CallSite counter(Lookup caller, String name, MethodType type) {
        return new Counter(type);
    }

    public static CallSite throwing(Lookup caller, String name, MethodType type) throws Exception {
        links++;
        switch (name) {
            case "checked": throw new Exception("checked");
            case "unchecked": throw new IllegalStateException("unchecked");
            default: throw new AssertionError(name);
        }
    }

    public static CallSite nothing(Lookup caller, String name, MethodType type) {
        return null;
    }

    public static CallSite otherType(Lookup caller, String name, MethodType type) {
        return new ConstantCallSite(MethodHandles.constant(int.class, 1));
    }

    public static Object noSite(Lookup caller, String name, MethodType type, Object... more) {
        return "text " + Arrays.toString(more);
    }

    /** Runs a call twice: most sites that did not link throw such an error again. */
    static void failure(String name, Supplier<Object> call) {
        for (int i = 0; i < 2; i++) {
            try {
                System.out.println(name + " " + call.get());
            } catch (Throwable e) {
                System.out.println(name + " " + e.getClass().getName() + ": " + message(e) + ", "
                        + (e.getCause() == null ? null : e.getCause().getClass().getName()));
            }
        }
    }

    /** Without the text of a method handle, which each JVM writes in its own way. */
    private static String message(Throwable error) {
        return String.valueOf(error.getMessage()).replaceAll(".*should be of type", "should be of type");
    }
}
