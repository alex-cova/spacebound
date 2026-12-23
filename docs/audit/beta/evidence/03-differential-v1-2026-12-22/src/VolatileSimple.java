public class VolatileSimple {
    static volatile int v = 0;
    public static void main(String[] args) throws Exception {
        Thread t = new Thread(() -> { v = 42; });
        t.start();
        t.join();
        System.out.println("v=" + v);
    }
}
