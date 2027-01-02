import java.lang.invoke.MethodHandles;
import java.lang.invoke.VarHandle;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.HexFormat;

/** Numbers in the bytes of arrays and buffers, through variable handles. */
public class ByteViews {
    private static final VarHandle SHORT_BIG = MethodHandles.byteBufferViewVarHandle(short[].class, ByteOrder.BIG_ENDIAN);
    private static final VarHandle CHAR_LITTLE = MethodHandles.byteBufferViewVarHandle(char[].class, ByteOrder.LITTLE_ENDIAN);
    private static final VarHandle INT_BIG = MethodHandles.byteBufferViewVarHandle(int[].class, ByteOrder.BIG_ENDIAN);
    private static final VarHandle INT_LITTLE = MethodHandles.byteBufferViewVarHandle(int[].class, ByteOrder.LITTLE_ENDIAN);
    private static final VarHandle LONG_BIG = MethodHandles.byteBufferViewVarHandle(long[].class, ByteOrder.BIG_ENDIAN);
    private static final VarHandle LONG_NATIVE = MethodHandles.byteBufferViewVarHandle(long[].class, ByteOrder.nativeOrder());
    private static final VarHandle FLOAT_BIG = MethodHandles.byteBufferViewVarHandle(float[].class, ByteOrder.BIG_ENDIAN);
    private static final VarHandle DOUBLE_LITTLE = MethodHandles.byteBufferViewVarHandle(double[].class, ByteOrder.LITTLE_ENDIAN);
    private static final VarHandle ARRAY_INT = MethodHandles.byteArrayViewVarHandle(int[].class, ByteOrder.BIG_ENDIAN);
    private static final VarHandle ARRAY_LONG = MethodHandles.byteArrayViewVarHandle(long[].class, ByteOrder.LITTLE_ENDIAN);
    private static final VarHandle ARRAY_DOUBLE = MethodHandles.byteArrayViewVarHandle(double[].class, ByteOrder.BIG_ENDIAN);

    public static void main(String[] args) throws Exception {
        // Newer JDKs refuse atomic access to a buffer in an array.
        attempt("heap", () -> buffer("heap", ByteBuffer.allocate(48)));
        buffer("direct", ByteBuffer.allocateDirect(48));
        attempt("slice", () -> buffer("slice", ByteBuffer.allocate(64).position(8).slice()));
        attempt("array", () -> array());
        fails();
        order(args.length == 0 ? "BIG_ENDIAN" : args[0]);
        threads();
    }

    private static void show(String name, ByteBuffer buffer) {
        byte[] bytes = new byte[buffer.capacity()];
        buffer.duplicate().clear().get(bytes);
        System.out.println(name + " " + HexFormat.of().formatHex(bytes));
    }

    private static String buffer(String name, ByteBuffer buffer) {
        SHORT_BIG.set(buffer, 1, (short) -2);
        CHAR_LITTLE.setVolatile(buffer, 4, 'é');
        INT_BIG.set(buffer, 7, 0x01020304);
        INT_LITTLE.setRelease(buffer, 12, -5);
        LONG_BIG.setOpaque(buffer, 16, 0x1122334455667788L);
        LONG_NATIVE.set(buffer, 24, Long.MIN_VALUE + 3);
        FLOAT_BIG.set(buffer, 32, -1.5f);
        DOUBLE_LITTLE.set(buffer, 40, Math.PI);
        show(name, buffer);
        System.out.println((short) SHORT_BIG.get(buffer, 1) + " " + (char) CHAR_LITTLE.getAcquire(buffer, 4) + " "
            + (int) INT_BIG.get(buffer, 7) + " " + (int) INT_LITTLE.getVolatile(buffer, 12) + " " + (long) LONG_BIG.get(buffer, 16) + " "
            + (long) LONG_NATIVE.getOpaque(buffer, 24) + " " + (float) FLOAT_BIG.get(buffer, 32) + " " + (double) DOUBLE_LITTLE.getVolatile(buffer, 40));
        System.out.println((int) INT_LITTLE.getAndAdd(buffer, 12, 7) + " " + (int) INT_BIG.getAndAdd(buffer, 8, 300) + " "
            + (long) LONG_BIG.getAndBitwiseOr(buffer, 16, 0xffL) + " " + (long) LONG_NATIVE.getAndBitwiseXorAcquire(buffer, 24, -1L) + " "
            + (long) LONG_BIG.getAndBitwiseAndRelease(buffer, 16, 0xffffL) + " " + (float) FLOAT_BIG.getAndSet(buffer, 32, 2.25f));
        System.out.println(LONG_BIG.compareAndSet(buffer, 16, 0x77ffL, 9L) + " " + LONG_BIG.compareAndSet(buffer, 16, 0x77ffL, 10L) + " "
            + (int) INT_BIG.compareAndExchange(buffer, 36, 0, 77) + " " + (int) INT_BIG.compareAndExchangeAcquire(buffer, 36, 0, 78) + " "
            + DOUBLE_LITTLE.compareAndSet(buffer, 40, Math.PI, -0.0) + " " + (double) DOUBLE_LITTLE.compareAndExchange(buffer, 40, 0.0, 1.0) + " "
            + INT_LITTLE.weakCompareAndSetPlain(buffer, 0, 99, 100));
        INT_LITTLE.getAndAdd(buffer, 12, 1);
        LONG_BIG.set(buffer, 24, 'x');
        show(name, buffer);
        return "done";
    }

    private static String array() {
        byte[] bytes = new byte[24];
        ARRAY_INT.set(bytes, 3, 0x0a0b0c0d);
        ARRAY_INT.setVolatile(bytes, 8, 40);
        System.out.println((int) ARRAY_INT.getAndAdd(bytes, 8, 2) + " " + (int) ARRAY_INT.getVolatile(bytes, 8) + " " + ARRAY_INT.compareAndSet(bytes, 8, 42, 43));
        ARRAY_LONG.set(bytes, 16, 5);
        long read = (int) ARRAY_INT.get(bytes, 3);
        System.out.println((long) ARRAY_LONG.getAndSet(bytes, 16, 6L) + " " + (long) ARRAY_LONG.get(bytes, 16) + " " + read);
        ARRAY_DOUBLE.set(bytes, 16, 1.25f);
        System.out.println((double) ARRAY_DOUBLE.getVolatile(bytes, 16) + " " + HexFormat.of().formatHex(bytes));
        return "done";
    }

    private interface Try {
        Object run() throws Throwable;
    }

    private static void attempt(String name, Try work) {
        try {
            System.out.println(name + ": " + work.run());
        } catch (Throwable e) {
            System.out.println(name + ": " + e);
        }
    }

    private static void fails() {
        ByteBuffer buffer = ByteBuffer.allocate(16).limit(12), readOnly = buffer.asReadOnlyBuffer();
        byte[] bytes = new byte[8];
        attempt("past the limit", () -> (int) INT_BIG.get(buffer, 9));
        attempt("before the start", () -> (long) LONG_BIG.get(buffer, -1));
        attempt("too short", () -> (long) ARRAY_LONG.get(new byte[3], 0));
        attempt("read only", () -> { INT_BIG.set(readOnly, 0, 1); return null; });
        attempt("read from read only", () -> (int) INT_BIG.get(readOnly, 0));
        attempt("not aligned", () -> (int) INT_BIG.getVolatile(buffer, 2));
        attempt("not aligned in an array", () -> (int) ARRAY_INT.getAndAdd(bytes, 1, 1));
        attempt("adding to a short", () -> (short) SHORT_BIG.getAndAdd(buffer, 2, (short) 1));
        attempt("adding to a double", () -> (double) DOUBLE_LITTLE.getAndAdd(buffer, 0, 1.0));
        attempt("volatile write to read only", () -> { INT_BIG.setVolatile(readOnly, 0, 1); return null; });
        attempt("volatile past the limit", () -> (int) INT_BIG.getVolatile(buffer, 9));
        attempt("plain compare on a heap buffer", () -> INT_BIG.weakCompareAndSetPlain(buffer, 0, 0, 1));
        attempt("plain compare in an array", () -> ARRAY_INT.weakCompareAndSetPlain(bytes, 0, 0, 1));
        attempt("no buffer", () -> (int) INT_BIG.get((ByteBuffer) null, 0));
    }

    /** With a class and an order that only the running program knows. */
    private static void order(String name) {
        ByteOrder order = name.equals("BIG_ENDIAN") ? ByteOrder.BIG_ENDIAN : ByteOrder.LITTLE_ENDIAN;
        for (Class<?> type : new Class<?>[] {int[].class, byte[].class}) {
            attempt(type.getSimpleName(), () -> {
                VarHandle handle = MethodHandles.byteBufferViewVarHandle(type, order);
                ByteBuffer buffer = ByteBuffer.allocateDirect(4);
                handle.set(buffer, 0, 258);
                return buffer.get(2) + " " + buffer.get(3);
            });
        }
    }

    private static void threads() throws InterruptedException {
        ByteBuffer shared = ByteBuffer.allocateDirect(16);
        Thread[] threads = new Thread[4];
        for (int i = 0; i < threads.length; i++) {
            threads[i] = new Thread(() -> {
                for (int j = 0; j < 20000; j++) LONG_BIG.getAndAdd(shared, 8, 3L);
            });
            threads[i].start();
        }
        for (Thread thread : threads) thread.join();
        System.out.println(shared.getLong(8));
    }
}
