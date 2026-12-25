import java.util.ArrayList;
import java.util.List;
import java.util.function.Function;

/** Compiled for Java 8: joins strings with builders, and reaches private members through accessors. */
public class Legacy {
    private int total = 1;

    interface Shape {
        int sides();

        default String describe() { return getClass().getSimpleName() + " with " + sides() + " sides"; }

        static Shape square() { return () -> 4; }
    }

    private class Counter implements Shape {
        private int count;

        private Counter(int start) { count = start; }

        @Override
        public int sides() { return total += count; }
    }

    private static class Resource implements AutoCloseable {
        @Override
        public void close() { System.out.println("closed"); }
    }

    enum Size { SMALL, LARGE }

    static int number(String name) {
        switch (name) {
            case "one": return 1;
            case "two": return 2;
            default: return name.length();
        }
    }

    public static void main(String[] args) {
        Legacy legacy = new Legacy();
        Counter counter = legacy.new Counter(2);
        counter.count++;
        System.out.println(counter.describe() + ", total " + legacy.total + ' ' + 1.5 + true + null);
        System.out.println(Shape.square().sides() + number("two") + number("three"));
        try (Resource resource = new Resource()) {
            System.out.println(resource != null);
        }
        List<String> names = new ArrayList<>();
        Function<String, Integer> size = String::length;
        for (Size each : Size.values()) {
            switch (each) {
                case SMALL: names.add(each.name()); break;
                default: names.add(each + "=" + size.apply(each.name()));
            }
        }
        System.out.println(names);
        try {
            System.out.println(((Object) names).equals(null) + " " + names.get(5));
        } catch (IndexOutOfBoundsException e) {
            System.out.println(e.getMessage());
        }
    }
}
