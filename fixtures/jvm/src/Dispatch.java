import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.function.Supplier;

/** Which method a call reaches. */
public class Dispatch {
    interface Named { default String name() { return "Named"; } static String help() { return "Named.help"; } }
    interface Loud extends Named { @Override default String name() { return "Loud(" + Named.super.name() + ")"; } }
    interface Quiet extends Named { }
    interface Both extends Loud, Quiet { }
    interface Hidden { private String part() { return "part"; } default String whole() { return part() + self(); } String self(); private static int count() { return 3; } default int three() { return count(); } }
    static class A implements Quiet, Loud { }
    static class B implements Both { @Override public String name() { return "B+" + Both.super.name(); } }
    static class C extends B { }
    /** Has the method, but not the interface; its subclass has both. */
    static class Loose { public String name() { return "Loose"; } }
    static class Tight extends Loose implements Named { }
    static class Whole implements Hidden { public String self() { return "!"; } }

    static abstract class Shape<T extends Number> implements Comparable<Shape<?>> {
        abstract T area();
        Object describe() { return "shape " + area(); }
        @Override public int compareTo(Shape<?> other) { return Double.compare(area().doubleValue(), other.area().doubleValue()); }
        void accept(T value) { log.add("Shape.accept " + value); }
    }
    static class Square extends Shape<Integer> {
        final int side;
        Square(int side) { this.side = side; }
        @Override Integer area() { return side * side; }
        @Override String describe() { return "square " + super.describe(); }
        @Override void accept(Integer value) { log.add("Square.accept " + (value + 1)); super.accept(value); }
    }
    static class Circle extends Shape<Double> { @Override Double area() { return 3.0; } }

    static List<String> log = new ArrayList<>();
    static String pick(Object o) { return "Object"; }
    static String pick(String s) { return "String"; }
    static String pick(Integer i) { return "Integer"; }
    static String pick(long l) { return "long"; }
    static String pick(int... many) { return "ints" + many.length; }
    static String pick(Comparable<?> c) { return "Comparable"; }

    class Inner { int x = 10; class Deep { int sum() { return x + outer + Dispatch.this.outer; } } }
    int outer = 5;
    Inner.Deep deep() { return new Inner().new Deep(); }

    static class Early {
        Early() { log.add("Early sees " + show()); }
        String show() { return "early"; }
    }
    static class Late extends Early {
        final String constant = "constant"; final String built = "bui".concat("lt"); String plain = "plain"; int number = 4;
        { log.add("block " + number); }
        Late() { super(); log.add("Late sees " + show()); }
        @Override String show() { return constant + "," + built + "," + plain + "," + number; }
    }

    static Object cast(Object o) { return o; }

    public static void main(String[] args) {
        for (Named n : new Named[] {new A(), new B(), new C(), new Tight(), new Named() { }, new Quiet() { public String name() { return "anonymous"; } }}) System.out.println(n.name());
        System.out.println(Named.help() + " " + new Whole().whole() + new Whole().three());
        System.out.println(((Loose) new Tight()).name());

        Shape<?>[] shapes = {new Square(3), new Circle(), new Square(1)};
        for (Shape<?> s : shapes) System.out.println(s.describe() + " " + s.area());
        System.out.println(shapes[0].compareTo(shapes[1]) + " " + shapes[2].compareTo(shapes[1]) + " " + shapes[0].compareTo(shapes[0]));
        new Square(2).accept(7);
        @SuppressWarnings("unchecked") Shape<Number> raw = (Shape<Number>) (Shape<?>) new Square(2);
        raw.accept(8);
        try { raw.accept(1.5); } catch (ClassCastException e) { System.out.println("bridge: " + e.getMessage()); }
        System.out.println(log);
        log.clear();

        byte b = 1; char c = 'c'; Integer boxed = 5; Object hidden = "text";
        System.out.println(pick(b) + pick(c) + pick(boxed) + pick("s") + pick(hidden) + pick(1L) + pick() + pick(1, 2) + pick('a', 2) + pick(1.0) + pick((Object) 1));
        System.out.println(new Dispatch().deep().sum());
        new Late();
        System.out.println(log);

        Supplier<Supplier<String>> nested = () -> () -> "nested";
        System.out.println(nested.get().get());
        Comparator<String> order = Comparator.<String>naturalOrder().reversed();
        System.out.println(order.compare("a", "b") + " " + new Square(1).equals(new Square(1)));

        Object both = (Runnable & Named & java.io.Serializable) () -> log.add("both");
        ((Runnable) both).run();
        System.out.println(log + " " + ((Named) both).name() + " " + (both instanceof java.io.Serializable));
        Object only = (Runnable) () -> { };
        System.out.println((only instanceof java.io.Serializable) + " " + (only instanceof Cloneable) + " " + (only instanceof Named));
        log.clear();
        Runnable made = Late::new;
        made.run();
        System.out.println(log);
        try { System.out.println((java.io.Serializable) only); } catch (ClassCastException e) { System.out.println("not serializable"); }
        try { System.out.println((Cloneable) cast("s")); } catch (ClassCastException e) { System.out.println(e.getMessage()); }

        // Interfaces that nothing checked: the call itself must.
        Object plain = new Object();
        try { ((Named) cast(plain)).name(); } catch (ClassCastException e) { System.out.println(e.getMessage()); }
        try { ((Runnable) cast(new int[0])).run(); } catch (ClassCastException e) { System.out.println(e.getMessage()); }
        try { ((String) cast(new Whole())).length(); } catch (ClassCastException e) { System.out.println(e.getMessage()); }
        try { ((Whole[]) cast(new Object[0])).clone(); } catch (ClassCastException e) { System.out.println(e.getMessage()); }
        try { ((int[]) cast("s")).clone(); } catch (ClassCastException e) { System.out.println(e.getMessage()); }
    }
}
