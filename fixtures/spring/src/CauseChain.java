/** An uncaught exception reports its whole chain of causes. */
public class CauseChain {
    static void open() {
        throw new IllegalArgumentException("bad path");
    }

    static void load() {
        try {
            open();
        } catch (IllegalArgumentException e) {
            throw new IllegalStateException("cannot load", e);
        }
    }

    public static void main(String[] args) {
        try {
            load();
        } catch (IllegalStateException e) {
            throw new RuntimeException(e);
        }
    }
}
