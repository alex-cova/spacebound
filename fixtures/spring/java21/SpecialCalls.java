import java.lang.invoke.MethodHandle;
import java.lang.invoke.MethodHandles;
import java.lang.invoke.MethodType;
import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;

/** Calls of a method that the class of the object overrides, and of the default methods of a proxy. */
public class SpecialCalls {
    interface Greeter {
        String name();

        default String greet(String word) {
            return word + " " + name();
        }

        default int twice(int number) {
            return 2 * number;
        }

        default void fail() {
            throw new IllegalStateException("no " + name());
        }
    }

    static class Base implements Greeter {
        @Override
        public String name() {
            return "base";
        }

        long sum(long a, int b) {
            return a + b;
        }
    }

    static class Middle extends Base {}

    static class Derived extends Middle {
        @Override
        public String name() {
            return "derived";
        }

        @Override
        public String greet(String word) {
            return "overridden";
        }

        @Override
        long sum(long a, int b) {
            return -1;
        }

        static MethodHandle[] ofParents() throws ReflectiveOperationException {
            MethodHandles.Lookup lookup = MethodHandles.lookup();
            return new MethodHandle[] {
                lookup.findSpecial(Base.class, "name", MethodType.methodType(String.class), Derived.class),
                lookup.findSpecial(
                        Base.class, "sum", MethodType.methodType(long.class, long.class, int.class), Derived.class),
                lookup.findSpecial(Middle.class, "name", MethodType.methodType(String.class), Derived.class),
            };
        }

        static MethodHandle missing() throws ReflectiveOperationException {
            return MethodHandles.lookup()
                    .findSpecial(Base.class, "none", MethodType.methodType(String.class), Derived.class);
        }
    }

    private static void attempt(String what, Attempt attempt) {
        try {
            System.out.println(what + " " + attempt.run());
        } catch (Throwable e) {
            System.out.println(what + " " + e.getClass().getName() + " "
                    + e.getMessage().replaceAll("@[0-9a-f]+", ""));
        }
    }

    interface Attempt {
        Object run() throws Throwable;
    }

    public static void main(String[] args) throws Throwable {
        Derived derived = new Derived();
        MethodHandle[] parents = Derived.ofParents();
        MethodHandle name = parents[0];
        System.out.println(name.type() + " " + (String) name.invoke(derived) + " " + derived.name());
        MethodHandle sum = parents[1];
        System.out.println((long) sum.invoke(derived, 40L, 2) + " " + derived.sum(40, 2));
        MethodHandle through = parents[2];
        System.out.println((String) through.invoke(derived));

        Method greet = Greeter.class.getMethod("greet", String.class);
        MethodHandle own = MethodHandles.privateLookupIn(Greeter.class, MethodHandles.lookup())
                .unreflectSpecial(greet, Greeter.class);
        System.out.println(own.type() + " " + own.bindTo(derived).invokeWithArguments("hello"));

        InvocationHandler handler = (proxy, method, values) -> method.isDefault()
                ? InvocationHandler.invokeDefault(proxy, method, values) : "proxy";
        Greeter proxy = (Greeter) Proxy.newProxyInstance(
                SpecialCalls.class.getClassLoader(), new Class<?>[] {Greeter.class}, handler);
        System.out.println(proxy.greet("hi") + " " + proxy.twice(21) + " " + own.bindTo(proxy).invokeWithArguments("hey"));
        attempt("fails", () -> {
            proxy.fail();
            return null;
        });
        attempt("not a proxy", () -> InvocationHandler.invokeDefault(derived, greet, "x"));
        attempt("abstract", () -> InvocationHandler.invokeDefault(proxy, Greeter.class.getMethod("name")));
        attempt("not the caller", () -> MethodHandles.lookup()
                .findSpecial(Base.class, "name", MethodType.methodType(String.class), Derived.class));
        attempt("missing", Derived::missing);
    }
}
