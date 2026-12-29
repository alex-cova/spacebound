// Generics and bridges: covariant return overrides, generic interface implementation
// called through the erased bridge, bridge + raw types producing ClassCastException at
// the right place, heap pollution, varargs of generics, bounded types, recursive
// bounds, wildcard capture, static generic methods with explicit type arguments.
import java.util.*;
import java.util.function.*;

public class Generics {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }

    interface Source<T> { T get(); }
    static class StringSource implements Source<String> { public String get() { return "string-source"; } }
    static abstract class Animal implements Comparable<Animal> {
        abstract String name();
        Animal self() { return this; }
        public int compareTo(Animal o) { return name().compareTo(o.name()); }
        public String toString() { return name(); }
    }
    static class Dog extends Animal {
        String name() { return "dog"; }
        @Override Dog self() { return this; }
        String bark() { return "woof"; }
    }
    static class Cat extends Animal { String name() { return "cat"; } }
    static class Node<T extends Comparable<T>> {
        T value;
        Node(T v) { value = v; }
        boolean less(Node<T> o) { return value.compareTo(o.value) < 0; }
    }
    interface Transformer<A, B> { B apply(A a); }
    static class Lengther implements Transformer<String, Integer> { public Integer apply(String s) { return s.length(); } }
    static class Holder<T> {
        T value;
        void set(T v) { value = v; }
        T get() { return value; }
    }
    static class IntHolder extends Holder<Integer> {
        @Override void set(Integer v) { super.set(v * 2); }
        @Override Integer get() { return super.get() + 1; }
    }
    static <T extends Comparable<? super T>> T max(Collection<? extends T> c) {
        T best = null;
        for (T t : c) if (best == null || t.compareTo(best) > 0) best = t;
        return best;
    }
    @SafeVarargs static <T> List<T> listOf(T... xs) { return new ArrayList<>(Arrays.asList(xs)); }
    static <T> T first(List<T> l) { return l.get(0); }
    static double sum(Collection<? extends Number> nums) { double s = 0; for (Number n : nums) s += n.doubleValue(); return s; }
    static void fill(List<? super Integer> l) { for (int i = 0; i < 3; i++) l.add(i); }
    static <T> void swap(List<T> l, int i, int j) { T t = l.get(i); l.set(i, l.get(j)); l.set(j, t); }
    static void swapAny(List<?> l) { swap(l, 0, 1); }
    @SuppressWarnings("unchecked") static <T> T unsafeCast(Object o) { return (T) o; }
    static <E extends Enum<E>> String enumNames(Class<E> c) { StringBuilder sb = new StringBuilder(); for (E e : c.getEnumConstants()) sb.append(e.name()); return sb.toString(); }
    enum Suit { CLUBS, HEARTS }

    @SuppressWarnings({"unchecked", "rawtypes"})
    public static void main(String[] args) {
        Source<String> src = new StringSource();
        Source raw = src;
        p("bridge via raw", raw.get() + " " + src.get().length());
        Animal a = new Dog();
        p("covariant return", a.self().getClass().getSimpleName() + " " + new Dog().self().bark());
        List<Animal> animals = new ArrayList<>(List.of(new Dog(), new Cat()));
        Collections.sort(animals);
        p("Comparable bridge", animals + " " + max(animals));
        Comparable rawCmp = new Dog();
        try { rawCmp.compareTo("not an animal"); } catch (ClassCastException e) { p("bridge CCE", e.getMessage()); }
        Transformer t = new Lengther();
        p("transformer", t.apply("four"));
        try { t.apply(42); } catch (ClassCastException e) { p("transformer CCE", e.getMessage()); }
        Holder<Integer> h = new IntHolder();
        h.set(5);
        p("holder bridges", h.get() + " " + h.value);
        Holder rawH = h;
        try { rawH.set("str"); } catch (ClassCastException e) { p("holder set CCE", e.getMessage()); }
        List<String> strings = new ArrayList<>();
        List rawList = strings;
        rawList.add(42);
        p("heap pollution stored", strings.size());
        try { String s = strings.get(0); p("polluted get", s); } catch (ClassCastException e) { p("polluted get CCE", e.getMessage()); }
        Object viaObject = strings.get(0);
        p("polluted as Object no CCE", viaObject);
        try { p("polluted concat", "" + strings.get(0)); } catch (ClassCastException e) { p("polluted concat CCE", e.getMessage()); }
        try { int len = strings.get(0).length(); p("polluted length", len); } catch (ClassCastException e) { p("polluted length CCE", e.getMessage()); }
        Integer notString = Generics.<Integer>unsafeCast(5);
        p("unsafeCast ok", notString);
        try { String bad = Generics.<String>unsafeCast(5); p("unsafeCast assign", bad); } catch (ClassCastException e) { p("unsafeCast CCE", e.getMessage()); }
        Object unchecked = Generics.<String>unsafeCast(5);
        p("unsafeCast to Object no CCE", unchecked);
        List<Integer> ints = listOf(3, 1, 2);
        p("varargs generic", ints + " " + first(ints) + " " + listOf().size() + " " + listOf((Object) null).size());
        p("bounded", max(List.of(3, 9, 2)) + " " + max(List.of("b", "a")) + " " + sum(List.of(1, 2.5, 3L)));
        List<Number> nums = new ArrayList<>();
        fill(nums);
        p("super wildcard", nums);
        List<String> sw = new ArrayList<>(List.of("x", "y"));
        swapAny(sw);
        p("capture", sw);
        Node<String> n1 = new Node<>("a"), n2 = new Node<>("b");
        p("recursive bound", n1.less(n2) + " " + n2.less(n1));
        p("enum generic", enumNames(Suit.class) + " " + Enum.valueOf(Suit.class, "HEARTS").ordinal());
        Map<String, List<Integer>> multi = new TreeMap<>();
        multi.computeIfAbsent("a", k -> new ArrayList<>()).add(1);
        multi.computeIfAbsent("a", k -> new ArrayList<>()).add(2);
        p("nested generics", multi);
        Function<? super String, ? extends Number> f = String::length;
        p("wildcard function", f.apply("abc"));
        Object[] erased = new ArrayList<String>(List.of("q")).toArray();
        String[] typed = new ArrayList<String>(List.of("q")).toArray(new String[0]);
        p("toArray types", erased.getClass().getSimpleName() + " " + typed.getClass().getSimpleName());
        List<int[]> arrays = new ArrayList<>();
        arrays.add(new int[]{1, 2});
        p("generic of arrays", arrays.get(0)[1]);
        p("instanceof generic", (ints instanceof List<?>) + " " + (ints instanceof ArrayList<Integer>));
        p("class of generic", new ArrayList<String>().getClass() == new ArrayList<Integer>().getClass());
    }
}
