import java.lang.ref.WeakReference;

/** Cleared locals and dropped operands must not retain objects. */
public class StackSlots {
    public static void main(String[] args) {
        Object cleared = new Object();
        WeakReference<Object> weak = new WeakReference<>(cleared);
        cleared = null;
        System.gc();
        System.out.println("cleared=" + (weak.get() == null));

        Object live = new Object();
        WeakReference<Object> kept = new WeakReference<>(live);
        System.gc();
        System.out.println("live=" + (kept.get() == live));
    }
}
