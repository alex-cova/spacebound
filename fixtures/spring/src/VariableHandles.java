import java.lang.invoke.MethodHandles;
import java.lang.invoke.VarHandle;
import java.nio.ByteOrder;
import java.util.Arrays;
import java.util.concurrent.atomic.AtomicIntegerFieldUpdater;
import java.util.concurrent.atomic.AtomicLongFieldUpdater;
import java.util.concurrent.atomic.AtomicReferenceFieldUpdater;

/** VariableHandles on fields and elements of every type. */
public class VariableHandles {
    static class Cell {
        boolean flag;
        byte small = 1;
        byte next = 2;
        char letter = 'a';
        short number = -3;
        int count = 4;
        long total = 5;
        float ratio = 1.5f;
        double share = 2.5;
        String text = "six";
        volatile int updated;
        volatile long updatedLong;
        volatile String updatedText = "old";
        static int shared = 7;
        static byte sharedByte = -8;
        static String sharedText = "nine";
    }

    record Parts(boolean flag, byte small, char letter, short number, int count) {}

    static final VarHandle FLAG, SMALL, LETTER, NUMBER, COUNT, TOTAL, RATIO, SHARE, TEXT, SHARED, SHARED_BYTE, SHARED_TEXT;

    static {
        try {
            MethodHandles.Lookup lookup = MethodHandles.lookup();
            FLAG = lookup.findVarHandle(Cell.class, "flag", boolean.class);
            SMALL = lookup.findVarHandle(Cell.class, "small", byte.class);
            LETTER = lookup.findVarHandle(Cell.class, "letter", char.class);
            NUMBER = lookup.findVarHandle(Cell.class, "number", short.class);
            COUNT = lookup.findVarHandle(Cell.class, "count", int.class);
            TOTAL = lookup.findVarHandle(Cell.class, "total", long.class);
            RATIO = lookup.findVarHandle(Cell.class, "ratio", float.class);
            SHARE = lookup.findVarHandle(Cell.class, "share", double.class);
            TEXT = lookup.findVarHandle(Cell.class, "text", String.class);
            SHARED = lookup.findStaticVarHandle(Cell.class, "shared", int.class);
            SHARED_BYTE = lookup.findStaticVarHandle(Cell.class, "sharedByte", byte.class);
            SHARED_TEXT = lookup.findStaticVarHandle(Cell.class, "sharedText", String.class);
        } catch (ReflectiveOperationException e) {
            throw new ExceptionInInitializerError(e);
        }
    }

    static void fields() {
        Cell c = new Cell();
        System.out.println((boolean) FLAG.get(c) + " " + FLAG.compareAndSet(c, false, true) + " " + c.flag
            + " " + (boolean) FLAG.getAndSet(c, false) + " " + c.flag);
        SMALL.set(c, (byte) -128);
        System.out.println(c.small + " " + c.next + " " + (byte) SMALL.getAndAdd(c, (byte) -1) + " " + c.small + " " + c.next);
        System.out.println((byte) SMALL.compareAndExchange(c, (byte) 127, (byte) -1) + " " + c.small + " " + c.next);
        System.out.println((byte) SMALL.getAndBitwiseXor(c, (byte) 15) + " " + c.small + " " + (byte) SMALL.getVolatile(c));
        LETTER.setVolatile(c, '\uffff');
        System.out.println((int) c.letter + " " + (int) (char) LETTER.getAcquire(c) + " " + (int) (char) LETTER.getAndAdd(c, 'b') + " " + c.letter);
        System.out.println((short) NUMBER.getAndBitwiseAnd(c, (short) 0x7ffe) + " " + c.number + " "
            + NUMBER.weakCompareAndSetPlain(c, (short) 1, (short) 2) + " " + c.number);
        System.out.println((int) COUNT.getAndAddRelease(c, 10) + " " + c.count);
        System.out.println((long) TOTAL.getAndBitwiseOr(c, 1L << 40) + " " + c.total);
        System.out.println((float) RATIO.getAndAdd(c, 0.25f) + " " + c.ratio + " " + RATIO.compareAndSet(c, 1.75f, -0f) + " "
            + RATIO.compareAndSet(c, 0f, 1f) + " " + c.ratio);
        System.out.println((double) SHARE.getAndAdd(c, 0.5) + " " + c.share + " " + SHARE.compareAndSet(c, 3.0, Double.NaN)
            + " " + SHARE.compareAndSet(c, Double.NaN, 9.0) + " " + c.share);
        System.out.println((String) TEXT.getAndSet(c, "seven") + " " + c.text);
        SHARED.set(70);
        System.out.println((int) SHARED.getAndAdd(1) + " " + Cell.shared + " " + SHARED_BYTE.compareAndSet((byte) -8, (byte) 80)
            + " " + Cell.sharedByte + " " + (String) SHARED_TEXT.getAndSet("ten") + " " + Cell.sharedText);
    }

    /** The types of a call can differ from those of the field. */
    static void conversions() {
        Cell c = new Cell();
        System.out.println((long) TOTAL.getAndAdd(c, 1) + " " + c.total + " " + (long) TOTAL.getAndSet(c, 'x') + " " + c.total);
        System.out.println(TOTAL.compareAndSet(c, 120, (short) -1) + " " + c.total + " " + (double) TOTAL.get(c));
        System.out.println((long) COUNT.get(c) + " " + (long) SMALL.get(c) + " " + (int) LETTER.get(c) + " " + (float) SHARED_BYTE.get());
        SHARE.set(c, 7);
        RATIO.set(c, 3L);
        System.out.println(c.share + " " + c.ratio + " " + (double) RATIO.getAndAdd(c, 1) + " " + c.ratio);
        Object boxed = COUNT.get(c);
        TOTAL.setVolatile(c, Integer.valueOf(9));
        System.out.println(boxed + " " + boxed.getClass() + " " + c.total + " " + (Object) TOTAL.compareAndExchange(c, (Object) 9L, 10)
            + " " + c.total + " " + TOTAL.get(c));
        try {
            COUNT.set(c, (Object) "text");
        } catch (ClassCastException e) {
            System.out.println("not a number");
        }
        try {
            COUNT.set(c, (Object) null);
        } catch (NullPointerException e) {
            System.out.println("null");
        }
        SHARED.set(1);
        System.out.println((long) SHARED.getAndAdd((byte) 2) + " " + Cell.shared);
    }

    static void elements() {
        VarHandle bytes = MethodHandles.arrayElementVarHandle(byte[].class);
        VarHandle flags = MethodHandles.arrayElementVarHandle(boolean[].class);
        VarHandle chars = MethodHandles.arrayElementVarHandle(char[].class);
        VarHandle shorts = MethodHandles.arrayElementVarHandle(short[].class);
        VarHandle doubles = MethodHandles.arrayElementVarHandle(double[].class);
        VarHandle words = MethodHandles.arrayElementVarHandle(String[].class);
        byte[] b = {1, 2, 3, 4, 5};
        bytes.set(b, 1, (byte) -2);
        System.out.println((byte) bytes.getAndAdd(b, 2, (byte) 100) + " " + bytes.compareAndSet(b, 4, (byte) 5, (byte) -5)
            + " " + Arrays.toString(b));
        boolean[] f = new boolean[3];
        flags.setRelease(f, 1, true);
        System.out.println(Arrays.toString(f) + " " + flags.compareAndSet(f, 2, false, true) + " " + Arrays.toString(f));
        char[] c = "hello".toCharArray();
        System.out.println((char) chars.getAndSet(c, 0, 'j') + " " + new String(c));
        short[] s = {1, 2, 3};
        shorts.set(s, 2, Short.MIN_VALUE);
        System.out.println((short) shorts.getAndAdd(s, 2, (short) -1) + " " + Arrays.toString(s));
        double[] d = {1, 2};
        System.out.println((double) doubles.getAndAdd(d, 1, 0.5) + " " + Arrays.toString(d));
        String[] w = {"a", null};
        System.out.println(words.compareAndSet(w, 1, null, "b") + " " + Arrays.toString(w));
        try {
            System.out.println((byte) bytes.get(b, 5));
        } catch (IndexOutOfBoundsException e) {
            System.out.println(e.getClass().getName());
        }
        try {
            MethodHandles.arrayElementVarHandle(String.class);
        } catch (IllegalArgumentException e) {
            System.out.println(e.getMessage());
        }
    }

    static void views() {
        VarHandle ints = MethodHandles.byteArrayViewVarHandle(int[].class, ByteOrder.BIG_ENDIAN);
        VarHandle longs = MethodHandles.byteArrayViewVarHandle(long[].class, ByteOrder.LITTLE_ENDIAN);
        byte[] b = new byte[12];
        ints.set(b, 1, 0x01020384);
        longs.set(b, 4, -2L);
        System.out.println(Arrays.toString(b) + " " + (int) ints.get(b, 1) + " " + (long) longs.get(b, 3));
    }

    static void updaters() {
        var numbers = AtomicIntegerFieldUpdater.newUpdater(Cell.class, "updated");
        var longs = AtomicLongFieldUpdater.newUpdater(Cell.class, "updatedLong");
        var texts = AtomicReferenceFieldUpdater.newUpdater(Cell.class, String.class, "updatedText");
        Cell c = new Cell();
        System.out.println(numbers.incrementAndGet(c) + " " + numbers.getAndUpdate(c, x -> x * 10) + " " + c.updated);
        System.out.println(longs.addAndGet(c, 1L << 33) + " " + c.updatedLong);
        System.out.println(texts.compareAndSet(c, "old", "new") + " " + texts.getAndSet(c, "newer") + " " + c.updatedText);
        try {
            AtomicIntegerFieldUpdater.newUpdater(Cell.class, "count");
        } catch (IllegalArgumentException e) {
            System.out.println(e.getMessage());
        }
        try {
            AtomicIntegerFieldUpdater.newUpdater(Cell.class, "missing");
        } catch (RuntimeException e) {
            System.out.println(e);
        }
    }

    static void records() {
        Parts a = new Parts(true, (byte) -1, 'z', (short) 300, 5);
        System.out.println(a + " " + a.hashCode() + " " + a.equals(new Parts(true, (byte) -1, 'z', (short) 300, 5))
            + " " + a.equals(new Parts(true, (byte) -1, 'y', (short) 300, 5)));
    }

    static void missing(String name) {
        try {
            MethodHandles.lookup().findVarHandle(Cell.class, name, int.class);
            System.out.println("found " + name);
        } catch (ReflectiveOperationException e) {
            System.out.println(e);
        }
    }

    static void threads() throws InterruptedException {
        // Neighbours in one word: no update of one may undo one of the other.
        Cell c = new Cell();
        byte[] b = new byte[8];
        VarHandle bytes = MethodHandles.arrayElementVarHandle(byte[].class);
        Thread[] threads = new Thread[4];
        for (int t = 0; t < threads.length; t++) {
            int own = t;
            threads[t] = new Thread(() -> {
                for (int i = 0; i < 100_000; i++) {
                    b[own]++;
                    bytes.getAndAdd(b, 7, (byte) 1);
                    if (own == 0) c.small++;
                    if (own == 1) c.next++;
                }
            });
        }
        for (Thread t : threads) t.start();
        for (Thread t : threads) t.join();
        System.out.println(Arrays.toString(b) + " " + c.small + " " + c.next);
    }

    public static void main(String[] args) throws Exception {
        fields();
        conversions();
        elements();
        views();
        updaters();
        records();
        missing("count");
        missing("nothing");
        threads();
    }
}
