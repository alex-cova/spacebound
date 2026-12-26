import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.CharBuffer;
import java.nio.FloatBuffer;
import java.nio.IntBuffer;
import java.nio.LongBuffer;
import java.nio.ShortBuffer;
import java.util.Arrays;

/** Buffers outside the heap: single values, few bytes, many bytes and views. */
public class DirectBuffers {
    static void values(ByteBuffer buffer) {
        buffer.put((byte) -5).putShort((short) -300).putChar('\u20ac').putInt(1 << 30).putLong(-7L << 40);
        buffer.putFloat(1.5f).putDouble(-2.25);
        buffer.flip();
        System.out.println(buffer.get() + " " + buffer.getShort() + " " + (int) buffer.getChar() + " " + buffer.getInt()
                + " " + buffer.getLong() + " " + buffer.getFloat() + " " + buffer.getDouble() + " " + buffer.remaining());
        System.out.println(buffer.get(0) + " " + buffer.getShort(1) + " " + buffer.getInt(5) + " " + buffer.getDouble(21));
        buffer.clear();
    }

    static void bulk(ByteBuffer buffer) {
        for (int length : new int[] {0, 1, 5, 6, 7, 40}) {
            byte[] bytes = new byte[length];
            for (int i = 0; i < length; i++) {
                bytes[i] = (byte) (i * 37);
            }
            byte[] back = new byte[length + 2];
            buffer.clear().put(bytes).flip().get(back, 1, length);
            System.out.println(length + " " + buffer.position() + " " + Arrays.toString(back));
        }
        buffer.clear().limit(20);
        for (int i = 0; i < 20; i++) {
            buffer.put(i, (byte) i);
        }
        buffer.position(4);
        buffer.compact();
        System.out.println(buffer.position() + " " + buffer.get(0) + " " + buffer.get(15) + " " + buffer.limit());
        ByteBuffer part = buffer.duplicate().position(2).limit(6).slice();
        System.out.println(part + " " + part.get(0) + " " + part.isDirect() + " " + part.asReadOnlyBuffer().isReadOnly());
        ByteBuffer heap = ByteBuffer.allocate(4).put(part.duplicate()).flip();
        System.out.println(heap.equals(part) + " " + heap.hashCode() + " " + part.hashCode() + " " + heap.compareTo(part)
                + " " + part.put(3, (byte) 99).mismatch(heap));
        try {
            part.get(4);
        } catch (IndexOutOfBoundsException e) {
            System.out.println("outside");
        }
    }

    static void views(ByteBuffer buffer) {
        IntBuffer ints = buffer.clear().asIntBuffer();
        ints.put(new int[] {1, 2, 3}).put(4);
        LongBuffer longs = buffer.asLongBuffer();
        ShortBuffer shorts = buffer.asShortBuffer();
        CharBuffer chars = buffer.duplicate().position(16).slice().asCharBuffer();
        chars.put("text").flip();
        FloatBuffer floats = buffer.duplicate().order(buffer.order()).position(24).slice().order(buffer.order()).asFloatBuffer();
        floats.put(0, 2.5f);
        System.out.println(ints.get(2) + " " + ints.position() + " " + longs.get(0) + " " + shorts.get(1) + " " + chars + " "
                + floats.get(0) + " " + ints.order());
    }

    public static void main(String[] args) {
        for (ByteOrder order : new ByteOrder[] {ByteOrder.BIG_ENDIAN, ByteOrder.LITTLE_ENDIAN}) {
            ByteBuffer buffer = ByteBuffer.allocateDirect(64).order(order);
            values(buffer);
            bulk(buffer);
            views(buffer);
        }
    }
}
