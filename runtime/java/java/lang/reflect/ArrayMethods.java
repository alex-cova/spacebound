package java.lang.reflect;

/** Methods of <code>Array</code> that the runtime does not have. See the README of these sources. */
final class ArrayMethods {
    static boolean getBoolean(Object array, int index) {
        if (array instanceof boolean[] flags && isIndex(array, index)) return flags[index];
        throw wrong(array, index);
    }

    static byte getByte(Object array, int index) {
        if (array instanceof byte[] bytes && isIndex(array, index)) return bytes[index];
        throw wrong(array, index);
    }

    static char getChar(Object array, int index) {
        if (array instanceof char[] chars && isIndex(array, index)) return chars[index];
        throw wrong(array, index);
    }

    static short getShort(Object array, int index) {
        if (array instanceof short[] shorts && isIndex(array, index)) return shorts[index];
        return getByte(array, index);
    }

    static int getInt(Object array, int index) {
        if (array instanceof int[] ints && isIndex(array, index)) return ints[index];
        if (array instanceof char[] chars && isIndex(array, index)) return chars[index];
        return getShort(array, index);
    }

    static long getLong(Object array, int index) {
        if (array instanceof long[] longs && isIndex(array, index)) return longs[index];
        return getInt(array, index);
    }

    static float getFloat(Object array, int index) {
        if (array instanceof float[] floats && isIndex(array, index)) return floats[index];
        return getLong(array, index);
    }

    static double getDouble(Object array, int index) {
        if (array instanceof double[] doubles && isIndex(array, index)) return doubles[index];
        return getFloat(array, index);
    }

    static void setBoolean(Object array, int index, boolean value) {
        if (!(array instanceof boolean[] flags && isIndex(array, index))) throw wrong(array, index);
        flags[index] = value;
    }

    static void setByte(Object array, int index, byte value) {
        if (array instanceof byte[] bytes && isIndex(array, index)) bytes[index] = value;
        else setShort(array, index, value);
    }

    static void setChar(Object array, int index, char value) {
        if (array instanceof char[] chars && isIndex(array, index)) chars[index] = value;
        else setInt(array, index, value);
    }

    static void setShort(Object array, int index, short value) {
        if (array instanceof short[] shorts && isIndex(array, index)) shorts[index] = value;
        else setInt(array, index, value);
    }

    static void setInt(Object array, int index, int value) {
        if (array instanceof int[] ints && isIndex(array, index)) ints[index] = value;
        else setLong(array, index, value);
    }

    static void setLong(Object array, int index, long value) {
        if (array instanceof long[] longs && isIndex(array, index)) longs[index] = value;
        else setFloat(array, index, value);
    }

    static void setFloat(Object array, int index, float value) {
        if (array instanceof float[] floats && isIndex(array, index)) floats[index] = value;
        else setDouble(array, index, value);
    }

    static void setDouble(Object array, int index, double value) {
        if (!(array instanceof double[] doubles && isIndex(array, index))) throw wrong(array, index);
        doubles[index] = value;
    }

    static Object newArray(Class<?> componentType, int length) {
        return Array.newInstance(componentType, length);
    }

    static Object multiNewArray(Class<?> componentType, int[] dimensions) {
        return Array.newInstance(componentType, dimensions);
    }

    /** What the JVM throws for an array that holds something else, or that is too short. */
    private static RuntimeException wrong(Object array, int index) {
        if (array == null) return new NullPointerException();
        if (!array.getClass().isArray()) return new IllegalArgumentException("Argument is not an array");
        if (array instanceof Object[]) return new IllegalArgumentException("Argument is not an array of primitive type");
        if (!isIndex(array, index)) return new ArrayIndexOutOfBoundsException();
        return new IllegalArgumentException("argument type mismatch");
    }

    private static boolean isIndex(Object array, int index) {
        return index >= 0 && index < Array.getLength(array);
    }
}
