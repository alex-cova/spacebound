import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.reflect.Proxy;
import java.util.ArrayList;
import java.util.List;

/** Calls that need no table, and what they have to leave as it is. */
public class DirectCalls {
    static class Base {
        String only() { return "only of " + kind(); }
        String kind() { return "base"; }
        String shadowed() { return "base's"; }
        Base self() { return this; }
    }

    static class Middle extends Base {
        @Override String kind() { return "middle"; }
        @Override Middle self() { return this; }
    }

    abstract static class Again extends Middle {
        @Override abstract String kind();
        @Override abstract String shadowed();
    }

    static class Last extends Again {
        @Override String kind() { return "last"; }
        @Override String shadowed() { return "last's"; }
    }

    static class Lonely {
        int count;
        int next() { return ++count; }
        synchronized int failing(int[] values, int index) { return values[index]; }
    }

    interface Greeter {
        String greet(String name);
        default String twice(String name) { return greet(name) + " " + greet(name); }
    }

    interface Polite extends Greeter {
        @Override default String twice(String name) { return greet(name) + ", please"; }
    }

    static class Quiet implements Greeter {
        @Override public String greet(String name) { return name; }
    }

    static class Kind extends Quiet implements Polite {}

    @Retention(RetentionPolicy.RUNTIME)
    @interface Named { String value() default "none"; int[] numbers() default {1, 2}; }

    @Named("marked") static class Marked {}

    static Lonely lonely(boolean some) { return some ? new Lonely() : null; }

    static String first(Throwable t) {
        StackTraceElement at = t.getStackTrace()[0];
        return t.getClass().getName() + ": " + t.getMessage() + " at " + at.getMethodName() + ":" + at.getLineNumber();
    }

    /** Each call can fail in a place that shares its handlers with others. */
    static String attempts(Lonely object, int[] given, int step) {
        int[] values = given;
        StringBuilder log = new StringBuilder();
        try {
            log.append('a').append(object.next());
            try {
                log.append('b').append(values[step]);
                if (step == 2) throw new IllegalStateException("two");
                log.append('c').append(object.failing(values, step + 1));
            } catch (ArrayIndexOutOfBoundsException e) {
                log.append(" inner ").append(first(e));
                values = null;
                log.append(values.length);
            } finally {
                log.append(" finally");
            }
            log.append(object.next());
        } catch (NullPointerException | IllegalStateException e) {
            log.append(" outer ").append(first(e));
        }
        return log.toString();
    }

    /** The same local holds something else after each check. */
    static int reassigned(Lonely first) {
        Lonely object = first;
        int sum = object.next() + object.next();
        object = lonely(sum > 100);
        try {
            sum += object.next();
        } catch (NullPointerException e) {
            System.out.println(first(e));
            object = lonely(true);
        }
        for (int i = 0; i < 3; i++) {
            sum += object.next();
            if (i == 1) object = null;
            try {
                object.next();
            } catch (NullPointerException e) {
                System.out.println(i + " " + first(e));
                object = new Lonely();
            }
        }
        return sum;
    }

    static int nullArray(int[] values, Object lock) {
        synchronized (lock) {
            return values.length + values[0] + values[values.length - 1];
        }
    }

    public static void main(String[] args) {
        for (Base b : new Base[] {new Base(), new Middle(), new Last()}) {
            System.out.println(b.only() + " " + b.kind() + " " + b.shadowed() + " " + b.self().kind());
        }
        Middle middle = new Last();
        System.out.println(middle.self().shadowed() + " " + ((Again) middle).kind());

        int[] values = {5, 6, 7};
        for (int step = 0; step < 5; step++) System.out.println(attempts(lonely(step != 4), values, step));
        System.out.println(attempts(new Lonely(), null, 0));
        System.out.println(reassigned(new Lonely()));
        System.out.println(nullArray(values, "lock"));
        try {
            nullArray(null, "lock");
        } catch (NullPointerException e) {
            System.out.println(first(e));
        }

        List<Greeter> greeters = new ArrayList<>();
        greeters.add(new Quiet());
        greeters.add(new Kind());
        greeters.add(n -> "hi " + n);
        greeters.add((Greeter) Proxy.newProxyInstance(DirectCalls.class.getClassLoader(),
            new Class<?>[] {Greeter.class, Comparable.class},
            (proxy, method, a) -> method.getName() + a.length));
        for (Greeter g : greeters) System.out.println(g.greet("Ada") + " | " + g.twice("Bob"));
        Named named = Marked.class.getAnnotation(Named.class);
        System.out.println(named.value() + named.numbers().length + named.annotationType().getSimpleName());

        for (CharSequence text : new CharSequence[] {"text", new StringBuilder("built")}) {
            System.out.println(text.length() + " " + text.charAt(1) + " " + text);
        }
        Comparable<Object>[] things = new Comparable[] {"b", 3, Thread.State.NEW};
        Object[] others = {"a", 4, Thread.State.RUNNABLE};
        for (int i = 0; i < things.length; i++) System.out.println(Integer.signum(things[i].compareTo(others[i])));
    }
}
