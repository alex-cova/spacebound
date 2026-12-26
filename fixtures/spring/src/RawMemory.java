import java.lang.reflect.Field;
import java.util.Arrays;
import sun.misc.Unsafe;

/** {@code sun.misc.Unsafe}, as libraries use it. */
public class RawMemory {
    boolean flag;
    byte small = -1;
    char letter = 'x';
    short number = -300;
    float ratio = 1.5f;
    double share = 2.5;
    int count = 3;
    static long shared = 11;

    static class NoConstructor {
        int value = 5;
    }

    public static void main(String[] args) throws Exception {
        Field f = Unsafe.class.getDeclaredField("theUnsafe");
        f.setAccessible(true);
        Unsafe u = (Unsafe) f.get(null);
        System.out.println(u.addressSize() + " " + (u.pageSize() >= 4096) + " " + Unsafe.ARRAY_BYTE_INDEX_SCALE + " "
            + Unsafe.ARRAY_CHAR_INDEX_SCALE + " " + Unsafe.ARRAY_LONG_INDEX_SCALE + " " + u.arrayBaseOffset(byte[].class));
        RawMemory r = new RawMemory();
        for (String name : new String[] {"flag", "small", "letter", "number", "ratio", "share", "count"}) {
            long at = u.objectFieldOffset(RawMemory.class.getDeclaredField(name));
            switch (name) {
                case "flag" -> { u.putBoolean(r, at, true); System.out.println(u.getBoolean(r, at) + " " + r.flag); }
                case "small" -> { System.out.println(u.getByte(r, at)); u.putByteVolatile(r, at, (byte) 7); }
                case "letter" -> { System.out.println(u.getChar(r, at)); u.putChar(r, at, '\u20ac'); }
                case "number" -> { System.out.println(u.getShort(r, at)); u.putShort(r, at, (short) 9); }
                case "ratio" -> { System.out.println(u.getFloat(r, at)); u.putFloat(r, at, -1f); }
                case "share" -> { System.out.println(u.getDouble(r, at)); u.putDouble(r, at, -2.0); }
                default -> { System.out.println(u.compareAndSwapInt(r, at, 3, 4) + " " + u.getAndAddInt(r, at, 5)); }
            }
        }
        System.out.println(r.flag + " " + r.small + " " + r.letter + " " + r.number + " " + r.ratio + " " + r.share + " " + r.count);
        Field s = RawMemory.class.getDeclaredField("shared");
        System.out.println(u.getLong(u.staticFieldBase(s), u.staticFieldOffset(s)));

        byte[] bytes = new byte[16];
        long base = Unsafe.ARRAY_BYTE_BASE_OFFSET;
        u.putLong(bytes, base + 3, 0x0102030405060708L);
        u.putInt(bytes, base + 12, -2);
        System.out.println(Arrays.toString(bytes) + " " + u.getInt(bytes, base + 5) + " " + u.getShort(bytes, base + 10));
        char[] chars = "abcd".toCharArray();
        System.out.println(u.getInt(chars, Unsafe.ARRAY_CHAR_BASE_OFFSET + 2));

        long memory = u.allocateMemory(32);
        u.setMemory(memory, 32, (byte) 0);
        u.putByte(memory, (byte) -5);
        u.putInt(memory + 4, 123456789);
        u.putDouble(memory + 8, 0.125);
        u.copyMemory(memory, memory + 16, 16);
        memory = u.reallocateMemory(memory, 64);
        System.out.println(u.getByte(memory + 16) + " " + u.getInt(memory + 20) + " " + u.getDouble(memory + 24) + " " + u.getLong(memory));
        u.copyMemory(bytes, base, null, memory, 16);
        System.out.println(u.getShort(memory + 3));
        u.freeMemory(memory);
        try {
            u.allocateMemory(-1);
        } catch (IllegalArgumentException | OutOfMemoryError e) {
            System.out.println(e.getClass().getName());
        }
        u.ensureClassInitialized(NoConstructor.class);
        u.fullFence();
    }
}
