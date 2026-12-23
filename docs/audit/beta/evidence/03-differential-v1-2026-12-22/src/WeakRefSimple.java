import java.lang.ref.WeakReference;

public class WeakRefSimple {
    public static void main(String[] args) {
        Object o = new Object();
        WeakReference<Object> wr = new WeakReference<Object>(o);
        System.out.println("alive=" + (wr.get() != null));
        o = null;
        System.gc();
        System.out.println("afterGcNull=" + (wr.get() == null));
        System.out.println("afterGcAlive=" + (wr.get() != null));
    }
}
