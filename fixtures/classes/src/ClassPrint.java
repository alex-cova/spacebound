import java.util.*;

// Class objects used as plain Objects: printed, compared, cast, stored.
public class ClassPrint {
    enum Color { RED, GREEN { @Override public String toString() { return "g"; } } }
    interface Shape {}
    @interface Mark {}
    static abstract class Base implements Shape {}
    static final class Circle extends Base {}
    record P(int x) {}

    static String str(Object o) { return o.toString(); }
    static boolean same(Object a, Object b) { return a.equals(b); }
    static int hash(Object o) { return o.hashCode(); }
    static <T> String gen(T t) { return "<" + t + ">"; }

    public static void main(String[] args) {
        System.out.println(Color.class);
        System.out.println(Shape.class);
        System.out.println(Mark.class);
        System.out.println(Base.class);
        System.out.println(Circle.class);
        System.out.println(P.class);
        System.out.println(ClassPrint.class);
        System.out.println(String.class);
        System.out.println(Object.class);
        System.out.println(Integer.class);
        System.out.println(int.class);
        System.out.println(void.class);
        System.out.println(int[].class);
        System.out.println(String[][].class);
        System.out.println(Class.class);
        System.out.println(Runnable.class);
        System.out.println(List.class);
        System.out.println(ArrayList.class);
        System.out.println(Comparable.class);
        System.out.print(Color.class);
        System.out.println();
        System.out.println(Color.GREEN.getClass());
        System.out.println(Color.GREEN.getDeclaringClass());
        System.out.println(new Circle().getClass());

        Object o = Circle.class;
        System.out.println(o);
        System.out.println(str(o));
        System.out.println("c=" + Circle.class + " o=" + o + gen(Shape.class));
        System.out.println(String.valueOf(o));
        System.out.println(Objects.toString(o));
        System.out.println(new StringBuilder().append(o).append(Circle.class));

        System.out.println(same(Circle.class, o) + " " + same(o, String.class) + " " + same("x", o) + " " + same(o, "x"));
        System.out.println(hash(o) == hash(new Circle().getClass()));
        System.out.println(Circle.class.hashCode() == hash(o));
        System.out.println(Circle.class.equals(o));

        Object c = o.getClass();
        System.out.println(c);
        System.out.println(c == Class.class);
        System.out.println(c.getClass() == Class.class);

        Object s = String.class;
        System.out.println((s instanceof String) + " " + (s instanceof Class) + " " + (s instanceof CharSequence)
            + " " + (s instanceof java.lang.reflect.Type) + " " + (s instanceof java.io.Serializable));
        System.out.println(("x" instanceof Object) + " " + ((Object) "x" instanceof Class));
        System.out.println(Class.class.isInstance(s) + " " + String.class.isInstance(s));
        try {
            System.out.println((String) s);
        } catch (ClassCastException e) {
            System.out.println(e.getMessage());
        }
        Class<?> back = (Class<?>) s;
        System.out.println(back.getName());

        Object[] arr = {Circle.class, "s", 1, null};
        System.out.println(Arrays.toString(arr));
        Class<?>[] cs = {int.class, Shape.class};
        System.out.println(Arrays.toString(cs));
        Object[] strings = new String[1];
        try {
            strings[0] = String.class;
        } catch (ArrayStoreException e) {
            System.out.println(e.getMessage());
        }

        List<Object> list = new ArrayList<>();
        list.add(Color.class);
        list.add(P.class);
        System.out.println(list + " " + list.contains(P.class) + " " + list.indexOf(Circle.class));
        Map<Class<?>, String> map = new HashMap<>();
        map.put(Circle.class, "circle");
        map.put(String.class, "string");
        map.put(int.class, "int");
        System.out.println(map.get(Circle.class) + map.get(new Circle().getClass()) + map.get(int.class) + map.get(P.class));
        synchronized (Circle.class) {
            System.out.println("locked");
        }
    }
}
