import java.lang.ref.WeakReference;

public class WeakRef {
    public static void main(String[] args) {
        Object o = new Object();
        WeakReference<Object> wr = new WeakReference<>(o);
        System.out.println("alive=" + (wr.get() != null));
        o = null;
        for (int i = 0; i < 20; i++) {
            System.gc();
            try { Thread.sleep(10); } catch (InterruptedException e) { break; }
            if (wr.get() == null) {
                System.out.println("cleared-after=" + i);
                return;
            }
        }
        System.out.println("still=" + (wr.get() != null));
    }
}
