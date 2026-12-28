import java.io.Serializable;
import java.lang.annotation.Annotation;
import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Proxy;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;

/** Proxies with the same interfaces share a class; others do not. */
public class ProxyClasses {
    public interface Named { String name(); }
    public interface Coach extends Named, Serializable { String train(String who); }
    public interface Clock { int tick(); }
    interface Hidden { void hide(); }

    @Retention(RetentionPolicy.RUNTIME) public @interface Mark { String value() default "m"; }
    @Retention(RetentionPolicy.RUNTIME) public @interface Other {}
    @Mark static class One {}
    @Mark("x") @Other static class Two {}

    static Object make(InvocationHandler handler, Class<?>... types) {
        return Proxy.newProxyInstance(ProxyClasses.class.getClassLoader(), types, handler);
    }

    static String place(Class<?> type) {
        return type.getName().replaceAll("[0-9]+$", "") + " " + type.getModifiers();
    }

    public static void main(String[] args) throws Exception {
        InvocationHandler handler = (proxy, method, given) -> switch (method.getName()) {
            case "hashCode" -> 7;
            case "equals" -> proxy == given[0];
            case "toString" -> "proxy";
            case "tick" -> 3;
            default -> method.getName();
        };
        Object coach = make(handler, Coach.class);
        Object again = make((proxy, method, given) -> null, Coach.class);
        Object both = make(handler, Coach.class, Clock.class);
        Object swapped = make(handler, Clock.class, Coach.class);
        Object hidden = make(handler, Hidden.class);
        System.out.println((coach.getClass() == again.getClass()) + " " + (coach.getClass() == both.getClass())
            + " " + (both.getClass() == swapped.getClass()));
        for (Object each : new Object[] {coach, both, swapped, hidden}) {
            Class<?> type = each.getClass();
            System.out.println(place(type) + " " + type.getSuperclass().getName() + " " + Arrays.toString(type.getInterfaces()));
            System.out.println(Proxy.isProxyClass(type) + " " + type.isInterface() + " " + type.isSealed() + " " + type.isArray()
                + " " + (type.getClassLoader() == ProxyClasses.class.getClassLoader()) + " " + type.getAnnotations().length);
            for (Class<?> other : new Class<?>[] {Object.class, Named.class, Coach.class, Serializable.class, Clock.class, Hidden.class, type}) {
                System.out.print(other.isAssignableFrom(type) + "/" + other.isInstance(each) + "/" + type.isAssignableFrom(other) + " ");
            }
            System.out.println((each instanceof Named) + " " + (each instanceof Clock));
            System.out.println(each + " " + each.hashCode() + " " + each.equals(each) + " " + each.equals(coach));
        }
        try {
            Clock clock = (Clock) coach;
            System.out.println(clock.tick());
        } catch (ClassCastException e) {
            System.out.println("not a clock");
        }
        // An interface that extends the proxy's is not one of the proxy's.
        Object named = make(handler, Named.class);
        System.out.println((named instanceof Coach) + " " + Coach.class.isInstance(named) + " " + ((Named) both).name());
        // The methods of Object that a handler gets are different ones.
        Map<java.lang.reflect.Method, Integer> calls = new HashMap<>();
        Object counted = make((proxy, method, given) -> {
            calls.merge(method, 1, Integer::sum);
            return method.getReturnType() == int.class ? (Object) 1 : method.getReturnType() == boolean.class ? (Object) true : method.getName();
        }, Named.class);
        for (int i = 0; i < 2; i++) { System.out.print(counted + " " + counted.hashCode() + " " + counted.equals("") + " " + ((Named) counted).name() + " "); }
        java.util.List<java.lang.reflect.Method> distinct = new java.util.ArrayList<>();
        for (java.lang.reflect.Method each : calls.keySet()) { if (!distinct.contains(each)) { distinct.add(each); } }
        System.out.println(calls.size() + " " + distinct.size() + " " + new java.util.TreeMap<>(Map.of("counts", calls.values().toString())));
        Map<Class<?>, String> seen = new HashMap<>();
        for (Object each : new Object[] {coach, again, both, swapped, hidden, named}) {
            seen.merge(each.getClass(), "1", String::concat);
        }
        System.out.println(seen.size() + " " + seen.get(coach.getClass()) + " " + Class.forName(coach.getClass().getName(), true, ProxyClasses.class.getClassLoader()).equals(coach.getClass()));
        Annotation first = One.class.getAnnotation(Mark.class);
        Annotation second = Two.class.getAnnotation(Mark.class);
        Annotation third = Two.class.getAnnotation(Other.class);
        System.out.println((first.getClass() == second.getClass()) + " " + (first.getClass() == third.getClass()) + " "
            + Arrays.toString(first.getClass().getInterfaces()) + " " + first.equals(second) + " " + second);
        Thread[] threads = new Thread[4];
        Class<?>[] made = new Class<?>[4];
        for (int i = 0; i < threads.length; i++) {
            int at = i;
            threads[i] = new Thread(() -> made[at] = make(handler, Named.class, Clock.class, Hidden.class).getClass());
            threads[i].start();
        }
        for (Thread thread : threads) {
            thread.join();
        }
        System.out.println(made[0] == made[1] && made[1] == made[2] && made[2] == made[3]);
    }
}
