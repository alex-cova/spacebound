import java.lang.invoke.MethodHandles;
import java.lang.invoke.VarHandle;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Arrays;

/** Numbers in the bytes of arrays and buffers, in both orders. */
public class OpenBuffers {
    private static final VarHandle INTS = MethodHandles.byteArrayViewVarHandle(int[].class, ByteOrder.LITTLE_ENDIAN);
    private static final VarHandle LONGS =
            MethodHandles.byteArrayViewVarHandle(long[].class, ByteOrder.BIG_ENDIAN).withInvokeExactBehavior();
    private static final VarHandle CHARS = MethodHandles.byteArrayViewVarHandle(char[].class, ByteOrder.LITTLE_ENDIAN);
    private static final VarHandle SHORTS = MethodHandles.byteArrayViewVarHandle(short[].class, ByteOrder.BIG_ENDIAN);
    private static final VarHandle FLOATS = MethodHandles.byteArrayViewVarHandle(float[].class, ByteOrder.nativeOrder());
    private static final VarHandle DOUBLES = MethodHandles.byteArrayViewVarHandle(double[].class, ByteOrder.BIG_ENDIAN);

    public static void main(String[] args) {
        byte[] bytes = new byte[24];
        INTS.set(bytes, 1, 0x81020304);
        LONGS.set(bytes, 5, 0x8102030405060708L);
        CHARS.set(bytes, 13, '\u8001');
        SHORTS.set(bytes, 15, (short) -2);
        System.out.println(Arrays.toString(bytes));
        System.out.println((int) INTS.get(bytes, 1) + " " + (int) INTS.get(bytes, 3) + " " + (long) LONGS.get(bytes, 5));
        System.out.println((int) (char) CHARS.get(bytes, 13) + " " + (short) SHORTS.get(bytes, 15));
        FLOATS.set(bytes, 0, 1.5f);
        DOUBLES.set(bytes, 8, -2.25);
        System.out.println((float) FLOATS.get(bytes, 0) + " " + (double) DOUBLES.get(bytes, 8) + " " + Arrays.toString(bytes));
        try {
            INTS.get(bytes, 21);
        } catch (IndexOutOfBoundsException e) {
            System.out.println(e.getMessage());
        }
        try {
            INTS.set((byte[]) null, 0, 1);
        } catch (NullPointerException e) {
            System.out.println("no array");
        }

        for (ByteOrder order : new ByteOrder[] {ByteOrder.BIG_ENDIAN, ByteOrder.LITTLE_ENDIAN}) {
            for (ByteBuffer buffer : new ByteBuffer[] {ByteBuffer.allocate(200), ByteBuffer.allocateDirect(200)}) {
                buffer.order(order);
                numbers(buffer);
            }
        }
        byte[] same = new byte[40];
        for (int i = 0; i < same.length; i++) {
            same[i] = (byte) (i * 7);
        }
        ByteBuffer whole = ByteBuffer.wrap(same);
        whole.duplicate().position(5).put(whole.duplicate().limit(30));
        System.out.println(Arrays.toString(same));
    }

    private static void numbers(ByteBuffer buffer) {
        char[] chars = "Zürich, 日本 and \ud83d\ude00".toCharArray();
        buffer.asCharBuffer().put(chars);
        char[] charsBack = new char[chars.length];
        buffer.asCharBuffer().get(charsBack);
        System.out.println(buffer.order() + " " + buffer.isDirect() + " " + new String(charsBack) + " " + sum(buffer));

        int[] ints = {1, -2, 3, Integer.MIN_VALUE, 5, 6, 7, 8, 99};
        buffer.asIntBuffer().put(ints);
        int[] intsBack = new int[ints.length];
        buffer.asIntBuffer().get(intsBack);
        System.out.println(Arrays.toString(intsBack) + " " + sum(buffer) + " " + buffer.getInt(4));

        long[] longs = {1, -2, 3, Long.MIN_VALUE, 5, 6, 7, 8, 99};
        buffer.asLongBuffer().put(longs);
        long[] longsBack = new long[longs.length];
        buffer.asLongBuffer().get(longsBack);
        System.out.println(Arrays.toString(longsBack) + " " + sum(buffer) + " " + buffer.getLong(8));

        double[] doubles = {1, -2.5, 3, Double.MIN_VALUE, 5, 6, 7, 8, 1e300};
        buffer.asDoubleBuffer().put(doubles);
        double[] doublesBack = new double[doubles.length];
        buffer.asDoubleBuffer().get(doublesBack);
        System.out.println(Arrays.toString(doublesBack) + " " + sum(buffer) + " " + buffer.getDouble(8));

        short[] shorts = {1, -2, 3, Short.MIN_VALUE, 5, 6, 7, 8, 99};
        buffer.asShortBuffer().put(shorts);
        short[] shortsBack = new short[shorts.length];
        buffer.asShortBuffer().get(shortsBack);
        System.out.println(Arrays.toString(shortsBack) + " " + sum(buffer) + " " + buffer.getShort(2));

        float[] floats = {1, -2.5f, 3, Float.MIN_VALUE, 5, 6, 7, 8, 1e30f};
        buffer.asFloatBuffer().put(floats);
        float[] floatsBack = new float[floats.length];
        buffer.asFloatBuffer().get(floatsBack);
        System.out.println(Arrays.toString(floatsBack) + " " + sum(buffer) + " " + buffer.getFloat(4));
    }

    private static long sum(ByteBuffer buffer) {
        long sum = 0;
        for (int i = 0; i < buffer.capacity(); i++) {
            sum = sum * 31 + buffer.get(i);
        }
        return sum;
    }
}
