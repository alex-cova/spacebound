/** SpringApplication.run(Class, String[]) pattern: one-element Class[] of metadata tokens. */
public final class BootClassArray {
    static void run(Class<?> primary, String[] args) {
        Class<?>[] sources = new Class<?>[1];
        sources[0] = primary;
        System.out.println(sources[0].getName());
        System.out.println(sources.length);
    }

    public static void main(String[] args) {
        run(BootClassArray.class, args);
    }
}