public class FinalizerTest {
    static final Object lock = new Object();
    static int baseCount;
    static int throwCount;
    static Base[] kept;

    static class Base {
        protected void finalize() {
            synchronized (lock) { baseCount++; }
        }
    }

    static class Child extends Base {}

    static class Throwing {
        protected void finalize() {
            synchronized (lock) { throwCount++; }
            throw new RuntimeException("ignored finalizer failure");
        }
    }

    static void keep() {
        kept = new Base[5];
        for (int i = 0; i < kept.length; i++) kept[i] = new Base();
    }

    static void make() {
        for (int i = 0; i < 5; i++) {
            new Base();
            new Child();
            new Throwing();
        }
    }

    public static void main(String[] args) throws Exception {
        Thread keeper = new Thread(FinalizerTest::keep);
        keeper.start();
        keeper.join();
        for (int i = 0; i < 5; i++) {
            System.gc();
            Thread.sleep(10);
        }
        kept = null;
        Thread thread = new Thread(FinalizerTest::make);
        thread.start();
        thread.join();
        for (int i = 0; i < 400 && (baseCount < 15 || throwCount < 5); i++) {
            System.gc();
            Thread.sleep(10);
        }
        System.out.println("finalized " + baseCount + " " + throwCount);
        int base = baseCount;
        int thrown = throwCount;
        for (int i = 0; i < 10; i++) {
            System.gc();
            Thread.sleep(5);
        }
        System.out.println("once " + (baseCount == base && throwCount == thrown));
    }
}
