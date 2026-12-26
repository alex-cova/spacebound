import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

/** The methods that a class has from its superclasses and interfaces. */
public class PublicMethods {
    interface Named {
        String name();
        default String greeting() { return "hi " + name(); }
        default boolean isLong() { return name().length() > 3; }
        static String none() { return "none"; }
    }

    interface Polite extends Named {
        @Override default String greeting() { return "dear " + name(); }
        default char initial() { return name().charAt(0); }
    }

    static class Base {
        public String name() { return "base"; }
        public int size() { return 1; }
        public boolean isEmpty() { return false; }
        public static byte code() { return 7; }
        void hidden() {}
    }

    public static class Person extends Base implements Polite, Comparable<Person> {
        @Override public String name() { return "Ada"; }
        public short age() { return 36; }
        @Override public int compareTo(Person other) { return 0; }
    }

    static void list(Class<?> type) {
        List<String> found = new ArrayList<>();
        for (Method method : type.getMethods()) {
            if (method.getDeclaringClass() != Object.class) {
                found.add(method.getDeclaringClass().getSimpleName() + "." + method.getName()
                    + " " + method.getReturnType().getSimpleName() + " " + method.getParameterCount());
            }
        }
        Collections.sort(found);
        System.out.println(type.getSimpleName() + " " + found.size());
        for (String line : found) System.out.println("  " + line);
    }

    static void call(Object target, String name) throws Exception {
        Method method = Person.class.getMethod(name);
        Object result = method.invoke(target);
        System.out.println(method.getDeclaringClass().getSimpleName() + "." + name + " = " + result
            + " " + result.getClass().getSimpleName());
    }

    static class Broken extends IllegalStateException {}

    public static void main(String[] args) throws Exception {
        System.out.println(Base.class.getSuperclass() == Object.class);
        System.out.println(ArrayList.class.getSuperclass().getSuperclass().getSuperclass() == Object.class);
        System.out.println(Broken.class.getSuperclass().getSuperclass() == RuntimeException.class);
        list(Named.class);
        list(Polite.class);
        list(Base.class);
        list(Person.class);
        Person person = new Person();
        person.name();
        person.age();
        System.out.println(person.greeting() + person.size() + person.isEmpty() + Base.code() + person.isLong() + person.initial());
        call(person, "size");
        call(person, "isEmpty");
        call(person, "isLong");
        call(person, "age");
        call(person, "initial");
        call(null, "code");
        try {
            Person.class.getMethod("none");
        } catch (NoSuchMethodException e) {
            System.out.println(e.getMessage());
        }
    }
}
