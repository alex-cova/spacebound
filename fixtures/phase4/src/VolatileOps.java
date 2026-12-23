/** Volatile reads/writes of every field type, static and instance. */
public class VolatileOps {
    static volatile int si = 1;
    static volatile long sl = 2L;
    static volatile double sd = 0.5;
    static volatile String ss;
    static volatile boolean sb;

    static class Box {
        volatile int v;
        volatile long w;
        volatile Object o;
    }

    public static void main(String[] args) {
        si = 10;
        sl = 20L;
        sd = 2.5;
        ss = "hi";
        sb = true;
        Box b = new Box();
        b.v = 3;
        b.w = 4L;
        b.o = "obj";
        System.out.println(si + "/" + sl + "/" + sd + "/" + ss + "/" + sb);
        System.out.println(b.v + "/" + b.w + "/" + b.o);
        si = si + 5;
        System.out.println("rmw=" + si);
        sl = 0x123456789ABCDEFL;
        System.out.println("long=" + sl);
        b.o = null;
        System.out.println("null=" + (b.o == null));
    }
}
