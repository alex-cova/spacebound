import java.util.List;
import java.util.function.BiPredicate;
import java.util.function.Consumer;
import java.util.function.Function;
import java.util.function.Supplier;

/** References to methods of `Object` that name an interface. */
public class InterfaceRefs {
    interface Part {
        String name();
    }

    record Named(String name) implements Part {
    }

    enum Single implements Part {
        ONE
    }

    static <T extends Part & Comparable<T>> Function<T, Class<?>> both() {
        return T::getClass;
    }

    public static void main(String[] args) {
        List<Part> parts = List.of(new Named("x"), Single.ONE);
        System.out.println(parts.stream().map(Part::getClass).map(Class::getName).toList());
        System.out.println(parts.stream().map(Part::toString).toList());
        Function<Part, Integer> hash = Part::hashCode;
        System.out.println(hash.apply(parts.get(0)).equals(parts.get(0).hashCode()));
        BiPredicate<Part, Object> same = Part::equals;
        System.out.println(same.test(parts.get(0), new Named("x")) + " " + same.test(parts.get(1), "x"));
        Supplier<Class<?>> bound = parts.get(1)::getClass;
        System.out.println(bound.get());
        System.out.println(InterfaceRefs.<Single>both().apply(Single.ONE));
        Consumer<Part> wake = Part::notifyAll;
        synchronized (parts.get(0)) {
            wake.accept(parts.get(0));
        }
        try {
            wake.accept(parts.get(0));
        } catch (IllegalMonitorStateException e) {
            System.out.println("not the owner");
        }
        Function<Part, Class<?>> type = Part::getClass;
        try {
            type.apply(null);
        } catch (NullPointerException e) {
            System.out.println("null");
        }
    }
}
