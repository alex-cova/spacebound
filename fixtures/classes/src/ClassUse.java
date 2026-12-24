import java.util.*;

// Class objects inside other objects and collections, across collections.
public class ClassUse {
    interface Shape {}
    static class Circle implements Shape {}
    static class Box<T> {
        final T value;
        Box(T value) { this.value = value; }
        @Override public boolean equals(Object o) { return o instanceof Box<?> b && b.value.equals(value); }
        @Override public int hashCode() { return value.hashCode(); }
        @Override public String toString() { return "Box[" + value + "]"; }
    }
    record Tag(Class<?> type, Object other) {}

    static String describe(Object o) {
        if (o instanceof Class<?> c) { return "class object " + c.getSimpleName(); }
        if (o instanceof String s) { return "string " + s; }
        return "other " + o;
    }

    public static void main(String[] args) throws Exception {
        System.out.println(new Box<>(Circle.class));
        System.out.println(new Box<>(Circle.class).equals(new Box<>(Circle.class)));
        System.out.println(new Box<>(Circle.class).hashCode() == Circle.class.hashCode());
        Tag tag = new Tag(Shape.class, Circle.class);
        System.out.println(tag);
        System.out.println(tag.equals(new Tag(Shape.class, Circle.class)) + " " + tag.equals(new Tag(Shape.class, Shape.class)));
        System.out.println(describe(String.class) + ", " + describe("x") + ", " + describe(1));

        Object o = Circle.class;
        Set<Object> set = new HashSet<>();
        set.add(Circle.class);
        set.add(Shape.class);
        set.add(o);
        System.out.println(set.size() + " " + set.contains(Shape.class) + " " + set.contains(int.class));
        System.out.println(Objects.hash(Circle.class) == Objects.hash(o));
        System.out.println(Objects.equals(o, Circle.class));

        StringBuilder sb = new StringBuilder();
        for (Class<?> c = ArrayList.class; c != null; c = c.getSuperclass()) { sb.append(c).append(';'); }
        System.out.println(sb);
        for (int i = 0; i < 200000; i++) { new Box<>(Circle.class).toString(); }
        System.gc();
        System.out.println(set.contains(Circle.class) + " " + tag);
        synchronized (o) { o.notifyAll(); o.wait(1); }
        throw new IllegalStateException("bad type " + o);
    }
}
