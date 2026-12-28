package shapes;

public interface Named {
    String PREFIX = "the ";

    String name();

    default String title() { return PREFIX + name(); }

    static Named of(String name) { return () -> name; }
}
