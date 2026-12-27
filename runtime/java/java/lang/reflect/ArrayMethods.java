package java.lang.reflect;

/** Methods of <code>Array</code> that the runtime does not have. See the README of these sources. */
final class ArrayMethods {
    static boolean getBoolean(Object array, int index) {
        if (array instanceof boolean[] flags) return flags[index];
        throw wrong(array);
    }

    static byte getByte(Object array, int index) {
        if (array instanceof byte[] bytes) return bytes[index];
        throw wrong(array);
    }

    static char getChar(Object array, int index) {
        if (array instanceof char[] chars) return chars[index];
        throw wrong(array);
    }

    static short getShort(Object array, int index) {
        if (array instanceof short[] shorts) return shorts[index];
        return getByte(array, index);
    }

    static int getInt(Object array, int index) {
        if (array instanceof int[] ints) return ints[index];
        if (array instanceof char[] chars) return chars[index];
        return getShort(array, index);
    }

    static long getLong(Object array, int index) {
        if (array instanceof long[] longs) return longs[index];
        return getInt(array, index);
    }

    static float getFloat(Object array, int index) {
        if (array instanceof float[] floats) return floats[index];
        return getLong(array, index);
    }

    static double getDouble(Object array, int index) {
        if (array instanceof double[] doubles) return doubles[index];
        return getFloat(array, index);
    }

    static void setBoolean(Object array, int index, boolean value) {
        if (!(array instanceof boolean[] flags)) throw wrong(array);
        flags[index] = value;
    }

    static void setByte(Object array, int index, byte value) {
        if (array instanceof byte[] bytes) bytes[index] = value;
        else setShort(array, index, value);
    }

    static void setChar(Object array, int index, char value) {
        if (array instanceof char[] chars) chars[index] = value;
        else setInt(array, index, value);
    }

    static void setShort(Object array, int index, short value) {
        if (array instanceof short[] shorts) shorts[index] = value;
        else setInt(array, index, value);
    }

    static void setInt(Object array, int index, int value) {
        if (array instanceof int[] ints) ints[index] = value;
        else setLong(array, index, value);
    }

    static void setLong(Object array, int index, long value) {
        if (array instanceof long[] longs) longs[index] = value;
        else setFloat(array, index, value);
    }

    static void setFloat(Object array, int index, float value) {
        if (array instanceof float[] floats) floats[index] = value;
        else setDouble(array, index, value);
    }

    static void setDouble(Object array, int index, double value) {
        if (!(array instanceof double[] doubles)) throw wrong(array);
        doubles[index] = value;
    }

    static Object newArray(Class<?> componentType, int length) {
        return Array.newInstance(componentType, length);
    }

    static Object multiNewArray(Class<?> componentType, int[] dimensions) {
        return Array.newInstance(componentType, dimensions);
    }

    private static RuntimeException wrong(Object array) {
        if (array == null) return new NullPointerException();
        return new IllegalArgumentException(
                array.getClass().isArray() ? "argument type mismatch" : "Argument is not an array");
    }
}
