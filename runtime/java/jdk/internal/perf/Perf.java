package jdk.internal.perf;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;

/** The perf counters use ordinary direct buffers in a native image. */
public final class Perf {
    private static final Perf INSTANCE = new Perf();

    private Perf() {}

    public static Perf getPerf() {
        return INSTANCE;
    }

    public ByteBuffer attach(int lv) throws IOException {
        throw new IOException("a native image has no perf memory to attach");
    }

    public void detach(ByteBuffer buffer) {}

    public ByteBuffer createLong(String name, int variability, int units, long value) {
        ByteBuffer buffer = buffer(8);
        buffer.putLong(0, value);
        return buffer;
    }

    public ByteBuffer createString(String name, int variability, int units, String value, int maxLength) {
        byte[] bytes = value.getBytes();
        int length = Math.min(bytes.length, maxLength == 0 ? bytes.length : maxLength - 1);
        ByteBuffer buffer = buffer(Math.max(1, length + 1));
        buffer.put(bytes, 0, Math.max(0, length));
        buffer.put(length, (byte) 0);
        return buffer;
    }

    public ByteBuffer createString(String name, int variability, int units, String value) {
        return createString(name, variability, units, value, 0);
    }

    public ByteBuffer createByteArray(String name, int variability, int units, byte[] value, int maxLength) {
        int length = Math.min(value.length, maxLength == 0 ? value.length : maxLength);
        ByteBuffer buffer = buffer(Math.max(1, length));
        buffer.put(value, 0, Math.max(0, length));
        return buffer;
    }

    public long highResCounter() {
        return System.nanoTime();
    }

    public long highResFrequency() {
        return 1_000_000_000L;
    }

    private static ByteBuffer buffer(int size) {
        return ByteBuffer.allocateDirect(size).order(ByteOrder.nativeOrder());
    }
}
