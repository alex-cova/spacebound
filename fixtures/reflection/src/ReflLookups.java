import java.util.ArrayList;
import java.util.List;

/** The method that {@code Class.getMethod} picks where a class has several with the same name and parameters. */
public class ReflLookups {
    interface Plain { Object value(); default Number twice(int a) { return 2 * a; } }
    interface Text { CharSequence value(); static int count() { return 1; } }
    interface Both extends Plain, Text { }
    interface Narrow extends Plain, Text { String value(); }
    abstract static class Base implements Plain { @Override public abstract Object value(); }
    abstract static class Open implements Plain, Text { }
    abstract static class Late extends Base implements Narrow { @Override public abstract String value(); }
    static class Done extends Base implements Text {
        @Override public String value() { return "done"; }
        @Override public Integer twice(int a) { return a + a; }
        public static int count() { return 2; }
    }
    static class Child extends Done { }

    static void find(Class<?> type, String name, Class<?>... parameters) {
        try {
            System.out.println(type.getSimpleName() + ": " + type.getMethod(name, parameters));
        } catch (NoSuchMethodException e) {
            System.out.println(type.getSimpleName() + ": no " + e.getMessage());
        }
    }

    public static void main(String[] args) {
        List<Class<?>> types = List.of(
            Plain.class, Text.class, Both.class, Narrow.class, Base.class, Open.class, Late.class, Done.class, Child.class);
        for (Class<?> type : types) {
            find(type, "value");
            find(type, "twice", int.class);
            find(type, "count");
            find(type, "hashCode");
        }
        find(ArrayList.class, "clone");
        find(StringBuilder.class, "append", char.class);
        find(StringBuilder.class, "append", CharSequence.class);
        find(int[].class, "clone");
    }
}
