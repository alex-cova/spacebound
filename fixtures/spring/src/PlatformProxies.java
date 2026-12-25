import java.lang.reflect.InvocationHandler;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.util.ArrayList;
import java.util.Collection;
import java.util.Comparator;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.concurrent.Callable;
import java.util.concurrent.Executor;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Future;
import java.util.function.BiFunction;
import java.util.function.Consumer;
import java.util.function.Function;
import java.util.function.IntBinaryOperator;
import java.util.function.Predicate;
import java.util.function.Supplier;
import java.util.function.ToLongFunction;

/** Proxies for interfaces of the JDK, whose handler calls the object behind them. */
public class PlatformProxies {
    interface Named { String name(); }
    interface Coach extends Named, Supplier<String> { double pay(boolean late, char grade, long hours, float rate, byte b, short s); }

    static class Tea implements Coach, Comparable<Tea>, Callable<Integer>, Runnable {
        public String get() { return "tea"; }
        public String name() { return "green"; }
        public int compareTo(Tea other) { return 7; }
        public Integer call() throws Exception { throw new Exception("cold"); }
        public void run() { System.out.println("ran"); }
        public double pay(boolean late, char grade, long hours, float rate, byte b, short s) {
            return (late ? 1 : 2) + grade + hours * rate + b + s;
        }
    }

    static class Shout implements Function<String, String>, Predicate<String>, IntBinaryOperator, ToLongFunction<String> {
        public String apply(String text) { return text.toUpperCase(); }
        public boolean test(String text) { return text.isEmpty(); }
        public int applyAsInt(int left, int right) { return left / right; }
        public long applyAsLong(String text) { return text.length(); }
    }

    static String describe(Object[] given) {
        if (given == null) return "none";
        StringBuilder text = new StringBuilder();
        for (Object each : given) {
            boolean plain = each == null || each.getClass().getName().startsWith("java.lang.") || each instanceof Tea;
            text.append('[').append(plain ? each : "object").append(']');
        }
        return text.toString();
    }

    static Object wrap(Object target, Class<?>... types) {
        InvocationHandler handler = (proxy, method, given) -> {
            System.out.println("  " + method + " " + describe(given));
            try {
                return method.invoke(target, given);
            } catch (InvocationTargetException e) {
                throw e.getCause();
            }
        };
        return Proxy.newProxyInstance(PlatformProxies.class.getClassLoader(), types, handler);
    }

    static void attempt(String what, Callable<?> action) {
        try {
            System.out.println(what + ": " + action.call());
        } catch (Exception e) {
            System.out.println(what + ": " + e.getClass().getName() + " " + (e instanceof ClassCastException ? "" : e.getMessage()));
        }
    }

    @SuppressWarnings("unchecked")
    public static void main(String[] args) throws Exception {
        Tea tea = new Tea() { public String toString() { return "a tea"; } };
        Object cup = wrap(tea, Coach.class, Comparable.class, Callable.class, Runnable.class);
        Supplier<String> supplier = (Supplier<String>) cup;
        attempt("get", supplier::get);
        attempt("name", ((Coach) cup)::name);
        attempt("pay", () -> ((Coach) cup).pay(true, 'a', 1L << 33, 0.5f, (byte) -1, (short) 300));
        attempt("compareTo", () -> ((Comparable<Object>) cup).compareTo(tea));
        attempt("call", (Callable<?>) cup);
        attempt("toString", cup::toString);
        attempt("hashCode", () -> cup.hashCode() == tea.hashCode());
        Thread thread = new Thread((Runnable) cup);
        thread.start();
        thread.join();

        Object shout = wrap(new Shout(), Function.class, Predicate.class, IntBinaryOperator.class, ToLongFunction.class);
        Function<String, String> function = (Function<String, String>) shout;
        attempt("apply", () -> function.apply("ab"));
        attempt("andThen", () -> function.andThen(text -> text + "!").apply("z"));
        attempt("negate", () -> ((Predicate<String>) shout).negate().test(""));
        attempt("divide", () -> ((IntBinaryOperator) shout).applyAsInt(42, 6));
        attempt("divide by zero", () -> ((IntBinaryOperator) shout).applyAsInt(42, 0));
        attempt("length", () -> ((ToLongFunction<String>) shout).applyAsLong("four"));
        attempt("stream", () -> List.of("x", "").stream().filter((Predicate<String>) shout).map(function).toList());

        List<String> list = (List<String>) wrap(new ArrayList<>(List.of("b", "a")), List.class);
        list.add("c");
        for (String each : list) System.out.println(each);
        list.sort((Comparator<String>) wrap(Comparator.<String>reverseOrder(), Comparator.class));
        System.out.println(list.size() + " " + list);
        Map<String, Integer> map = (Map<String, Integer>) wrap(new TreeMap<>(Map.of("k", 1)), Map.class);
        map.put("r", 2);
        System.out.println(map.get("k") + " " + map.getOrDefault("z", 9) + " " + map.keySet());
        CharSequence text = (CharSequence) wrap("hello", CharSequence.class);
        System.out.println(text.length() + " " + text.charAt(1) + " " + text);
        Supplier<String> lambda = (Supplier<String>) wrap((Supplier<String>) () -> "lambda", Supplier.class);
        System.out.println(lambda.get());

        // Reflection describes these interfaces completely.
        for (Class<?> type : new Class<?>[] {Supplier.class, Function.class, Comparator.class, Comparable.class, List.class, Map.class,
            Collection.class, Set.class, Iterable.class, Iterator.class, CharSequence.class, Runnable.class, Callable.class,
            AutoCloseable.class, Consumer.class, BiFunction.class, Executor.class, ExecutorService.class, Future.class, Map.Entry.class}) {
            int count = 0;
            long names = 0;
            for (Method method : type.getDeclaredMethods()) {
                count += method.getParameterTypes().length;
                names += (method.toString() + method.getReturnType()).hashCode();
            }
            System.out.println(type + " " + type.getDeclaredMethods().length + " " + count + " " + names);
        }

        InvocationHandler wrong = (proxy, method, given) -> given == null ? "text" : null;
        Object bad = Proxy.newProxyInstance(PlatformProxies.class.getClassLoader(),
            new Class<?>[] {Coach.class, IntBinaryOperator.class, Iterable.class}, wrong);
        attempt("null for an int", () -> ((IntBinaryOperator) bad).applyAsInt(1, 2));
        attempt("text for an iterator", () -> ((Iterable<?>) bad).iterator());
        attempt("text for a name", () -> ((Coach) bad).name());
    }
}
