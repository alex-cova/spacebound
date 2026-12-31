/** Scoped values, which are a final feature from JDK 25 on. */
public class ScopedBindings {
    static final ScopedValue<String> USER = ScopedValue.newInstance();
    static final ScopedValue<Integer> DEPTH = ScopedValue.newInstance();

    static void show(String label) {
        System.out.println(label + " " + USER.isBound() + " " + USER.orElse("nobody") + " " + DEPTH.orElse(0));
    }

    public static void main(String[] args) throws Exception {
        show("before");
        ScopedValue.where(USER, "ada").where(DEPTH, 1).run(() -> {
            show("outer");
            ScopedValue.where(DEPTH, 2).run(() -> show("inner"));
            show("back");
            var other = new Thread(() -> show("other thread"));
            other.start();
            try {
                other.join();
            } catch (InterruptedException e) {
                throw new AssertionError(e);
            }
        });
        System.out.println(ScopedValue.where(USER, "bob").<String, RuntimeException>call(() -> USER.get() + "!"));
        try {
            ScopedValue.where(USER, "eve").run(() -> {
                throw new IllegalStateException("thrown inside " + USER.get());
            });
        } catch (IllegalStateException e) {
            System.out.println(e.getMessage());
        }
        show("after");
        try {
            USER.get();
        } catch (java.util.NoSuchElementException e) {
            System.out.println(e.getClass().getName());
        }
    }
}
