package java.io;

import java.lang.reflect.Field;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.SortedMap;
import java.util.SortedSet;

/**
 * Spacebound's basic object serializer. The wire format is documented as
 * Spacebound-specific: round-trips inside one compiled image are supported
 * for the ObjectRoundTrip surface (null, strings, boxes, primitive/reference
 * arrays, enums, common List/Set/Map implementations and Serializable classes
 * with an accessible no-argument constructor), while streams written by a
 * JVM are rejected.
 */
public class ObjectOutputStream extends OutputStream {
    private static final int MAGIC = 0x53425231;
    private static final int NULL = 0;
    private static final int REF = 1;
    private static final int STRING = 2;
    private static final int INT = 3;
    private static final int LONG = 4;
    private static final int BOOLEAN = 5;
    private static final int BYTE = 6;
    private static final int SHORT = 7;
    private static final int CHAR = 8;
    private static final int FLOAT = 9;
    private static final int DOUBLE = 10;
    private static final int BYTE_ARRAY = 11;
    private static final int BOOLEAN_ARRAY = 12;
    private static final int CHAR_ARRAY = 13;
    private static final int SHORT_ARRAY = 14;
    private static final int INT_ARRAY = 15;
    private static final int LONG_ARRAY = 16;
    private static final int FLOAT_ARRAY = 17;
    private static final int DOUBLE_ARRAY = 18;
    private static final int OBJECT_ARRAY = 19;
    private static final int LIST = 20;
    private static final int MAP = 21;
    private static final int SET = 22;
    private static final int OBJECT = 23;
    private static final int ENUM = 24;
    private static final int RESET = 25;

    private final DataOutputStream data;
    private final ArrayList<Object> handles = new ArrayList<>();
    private int depth;
    private boolean closed;

    public ObjectOutputStream(OutputStream out) throws IOException {
        if (out == null) {
            throw new NullPointerException("out");
        }
        this.data = new DataOutputStream(out);
        this.data.writeInt(MAGIC);
    }

    public final void writeObject(Object obj) throws IOException {
        if (closed) {
            throw new IOException("stream closed");
        }
        depth++;
        try {
            writeAny(obj);
        } finally {
            depth--;
        }
    }

    public PutField putFields() throws IOException {
        if (depth == 0) {
            throw new NotActiveException("not in call to writeObject");
        }
        throw new UnsupportedOperationException(
                "ObjectOutputStream.putFields is not supported by Spacebound's serialization format");
    }

    public void writeFields() throws IOException {
        if (depth == 0) {
            throw new NotActiveException("not in call to writeObject");
        }
        throw new UnsupportedOperationException(
                "ObjectOutputStream.writeFields is not supported by Spacebound's serialization format");
    }

    public void reset() throws IOException {
        ensureOpen();
        handles.clear();
        data.writeByte(RESET);
    }

    public void writeUnshared(Object obj) throws IOException {
        writeObject(obj);
    }

    protected void writeObjectOverride(Object obj) throws IOException {
        writeObject(obj);
    }

    public void defaultWriteObject() throws IOException {
    }

    public void useProtocolVersion(int version) throws IOException {
        if (version != 1 && version != 2) {
            throw new IllegalArgumentException("unsupported protocol version: " + version);
        }
    }

    /** Hook flags recorded by the compiler for this class hierarchy. */
    private static int serializationHooks(Class<?> type) {
        return 0;
    }

    private static boolean isBuiltInCollection(String name) {
        switch (name) {
            case "java.util.ArrayList":
            case "java.util.LinkedList":
            case "java.util.Vector":
            case "java.util.Stack":
            case "java.util.concurrent.CopyOnWriteArrayList":
            case "java.util.HashSet":
            case "java.util.LinkedHashSet":
            case "java.util.TreeSet":
            case "java.util.concurrent.CopyOnWriteArraySet":
            case "java.util.HashMap":
            case "java.util.LinkedHashMap":
            case "java.util.TreeMap":
            case "java.util.Hashtable":
            case "java.util.IdentityHashMap":
            case "java.util.concurrent.ConcurrentHashMap":
                return true;
            default:
                return false;
        }
    }

    private static String hookNames(int hooks) {
        StringBuilder names = new StringBuilder();
        if ((hooks & 1) != 0) names.append("writeObject, ");
        if ((hooks & 2) != 0) names.append("readObject, ");
        if ((hooks & 4) != 0) names.append("readObjectNoData, ");
        if ((hooks & 8) != 0) names.append("writeReplace, ");
        if ((hooks & 16) != 0) names.append("readResolve, ");
        if ((hooks & 32) != 0) names.append("serialPersistentFields, ");
        if ((hooks & 64) != 0) names.append("Externalizable, ");
        if ((hooks & 128) != 0) names.append("record, ");
        if (names.length() == 0) {
            return null;
        }
        names.setLength(names.length() - 2);
        return names.toString();
    }

    private static void checkSupported(Object value, Class<?> clazz) throws IOException {
        String name = clazz.getName();
        int hooks = serializationHooks(clazz);
        String hook = hookNames(hooks);
        if (hook != null && !isBuiltInCollection(name)) {
            throw new NotSerializableException(
                    name + ": custom serialization hooks (" + hook + ") are not supported");
        }
        if (value instanceof SortedMap
                && ((SortedMap<?, ?>) value).comparator() != null) {
            throw new NotSerializableException(
                    name + ": sorted collections with a comparator are not supported");
        }
        if (value instanceof SortedSet
                && ((SortedSet<?>) value).comparator() != null) {
            throw new NotSerializableException(
                    name + ": sorted collections with a comparator are not supported");
        }
    }

    public void write(int b) throws IOException {
        ensureOpen();
        data.write(b);
    }

    public void write(byte[] b) throws IOException {
        ensureOpen();
        data.write(b);
    }

    public void write(byte[] b, int off, int len) throws IOException {
        ensureOpen();
        data.write(b, off, len);
    }

    public void writeBoolean(boolean value) throws IOException { ensureOpen(); data.writeBoolean(value); }
    public void writeByte(int value) throws IOException { ensureOpen(); data.writeByte(value); }
    public void writeShort(int value) throws IOException { ensureOpen(); data.writeShort(value); }
    public void writeChar(int value) throws IOException { ensureOpen(); data.writeChar(value); }
    public void writeInt(int value) throws IOException { ensureOpen(); data.writeInt(value); }
    public void writeLong(long value) throws IOException { ensureOpen(); data.writeLong(value); }
    public void writeFloat(float value) throws IOException { ensureOpen(); data.writeFloat(value); }
    public void writeDouble(double value) throws IOException { ensureOpen(); data.writeDouble(value); }
    public void writeBytes(String value) throws IOException { ensureOpen(); data.writeBytes(value); }
    public void writeChars(String value) throws IOException { ensureOpen(); data.writeChars(value); }
    public void writeUTF(String value) throws IOException { ensureOpen(); data.writeUTF(value); }

    public abstract static class PutField {
        public abstract void put(String name, boolean val);

        public abstract void put(String name, byte val);

        public abstract void put(String name, char val);

        public abstract void put(String name, short val);

        public abstract void put(String name, int val);

        public abstract void put(String name, long val);

        public abstract void put(String name, float val);

        public abstract void put(String name, double val);

        public abstract void put(String name, Object val);

        public abstract void write(ObjectOutput output) throws IOException;
    }

    public void flush() throws IOException {
        data.flush();
    }

    public void close() throws IOException {
        if (!closed) {
            closed = true;
            data.close();
        }
    }

    private void ensureOpen() throws IOException {
        if (closed) {
            throw new IOException("stream closed");
        }
    }

    private int handleOf(Object value) {
        for (int i = 0; i < handles.size(); i++) {
            if (handles.get(i) == value) {
                return i;
            }
        }
        return -1;
    }

    private void writeStringValue(String value) throws IOException {
        int length = value.length();
        data.writeInt(length);
        for (int i = 0; i < length; i++) {
            data.writeChar(value.charAt(i));
        }
    }

    private void writeAny(Object value) throws IOException {
        if (value == null) {
            data.writeByte(NULL);
            return;
        }
        int existing = handleOf(value);
        if (existing >= 0) {
            data.writeByte(REF);
            data.writeInt(existing);
            return;
        }
        handles.add(value);

        if (value instanceof String) {
            data.writeByte(STRING);
            writeStringValue((String) value);
            return;
        }
        if (value instanceof Integer) { data.writeByte(INT); data.writeInt(((Integer) value).intValue()); return; }
        if (value instanceof Long) { data.writeByte(LONG); data.writeLong(((Long) value).longValue()); return; }
        if (value instanceof Boolean) { data.writeByte(BOOLEAN); data.writeBoolean(((Boolean) value).booleanValue()); return; }
        if (value instanceof Byte) { data.writeByte(BYTE); data.writeByte(((Byte) value).byteValue()); return; }
        if (value instanceof Short) { data.writeByte(SHORT); data.writeShort(((Short) value).shortValue()); return; }
        if (value instanceof Character) { data.writeByte(CHAR); data.writeChar(((Character) value).charValue()); return; }
        if (value instanceof Float) { data.writeByte(FLOAT); data.writeFloat(((Float) value).floatValue()); return; }
        if (value instanceof Double) { data.writeByte(DOUBLE); data.writeDouble(((Double) value).doubleValue()); return; }
        if (value instanceof Enum) {
            data.writeByte(ENUM);
            writeStringValue(value.getClass().getName());
            writeStringValue(((Enum<?>) value).name());
            return;
        }
        if (value instanceof byte[]) {
            byte[] array = (byte[]) value;
            data.writeByte(BYTE_ARRAY);
            data.writeInt(array.length);
            data.write(array);
            return;
        }
        if (value instanceof boolean[]) {
            boolean[] array = (boolean[]) value;
            data.writeByte(BOOLEAN_ARRAY);
            data.writeInt(array.length);
            for (int i = 0; i < array.length; i++) {
                data.writeBoolean(array[i]);
            }
            return;
        }
        if (value instanceof char[]) {
            char[] array = (char[]) value;
            data.writeByte(CHAR_ARRAY);
            data.writeInt(array.length);
            for (int i = 0; i < array.length; i++) {
                data.writeChar(array[i]);
            }
            return;
        }
        if (value instanceof short[]) {
            short[] array = (short[]) value;
            data.writeByte(SHORT_ARRAY);
            data.writeInt(array.length);
            for (int i = 0; i < array.length; i++) {
                data.writeShort(array[i]);
            }
            return;
        }
        if (value instanceof int[]) {
            int[] array = (int[]) value;
            data.writeByte(INT_ARRAY);
            data.writeInt(array.length);
            for (int i = 0; i < array.length; i++) {
                data.writeInt(array[i]);
            }
            return;
        }
        if (value instanceof long[]) {
            long[] array = (long[]) value;
            data.writeByte(LONG_ARRAY);
            data.writeInt(array.length);
            for (int i = 0; i < array.length; i++) {
                data.writeLong(array[i]);
            }
            return;
        }
        if (value instanceof float[]) {
            float[] array = (float[]) value;
            data.writeByte(FLOAT_ARRAY);
            data.writeInt(array.length);
            for (int i = 0; i < array.length; i++) {
                data.writeFloat(array[i]);
            }
            return;
        }
        if (value instanceof double[]) {
            double[] array = (double[]) value;
            data.writeByte(DOUBLE_ARRAY);
            data.writeInt(array.length);
            for (int i = 0; i < array.length; i++) {
                data.writeDouble(array[i]);
            }
            return;
        }
        if (value.getClass().isArray()) {
            Object[] array = (Object[]) value;
            data.writeByte(OBJECT_ARRAY);
            writeStringValue(value.getClass().getComponentType().getName());
            data.writeInt(array.length);
            for (int i = 0; i < array.length; i++) {
                writeAny(array[i]);
            }
            return;
        }
        checkSupported(value, value.getClass());
        if (value instanceof List) {
            List<?> list = (List<?>) value;
            data.writeByte(LIST);
            writeStringValue(value.getClass().getName());
            data.writeInt(list.size());
            for (int i = 0; i < list.size(); i++) {
                writeAny(list.get(i));
            }
            return;
        }
        if (value instanceof Set) {
            Set<?> set = (Set<?>) value;
            data.writeByte(SET);
            writeStringValue(value.getClass().getName());
            data.writeInt(set.size());
            for (Object each : set) {
                writeAny(each);
            }
            return;
        }
        if (value instanceof Map) {
            Map<?, ?> map = (Map<?, ?>) value;
            data.writeByte(MAP);
            writeStringValue(value.getClass().getName());
            data.writeInt(map.size());
            for (Map.Entry<?, ?> entry : map.entrySet()) {
                writeAny(entry.getKey());
                writeAny(entry.getValue());
            }
            return;
        }
        if (!(value instanceof Serializable)) {
            throw new NotSerializableException(value.getClass().getName());
        }
        data.writeByte(OBJECT);
        Class<?> clazz = value.getClass();
        writeStringValue(clazz.getName());
        ArrayList<Field> fields = new ArrayList<>();
        collectFields(clazz, fields);
        data.writeInt(fields.size());
        for (int i = 0; i < fields.size(); i++) {
            Field field = fields.get(i);
            writeStringValue(field.getDeclaringClass().getName());
            writeStringValue(field.getName());
            try {
                field.setAccessible(true);
                writeAny(field.get(value));
            } catch (Exception e) {
                throw new IOException("cannot serialize field " + field + ": " + e);
            }
        }
    }

    private static void collectFields(Class<?> clazz, ArrayList<Field> out) {
        if (clazz == null || clazz == Object.class || !Serializable.class.isAssignableFrom(clazz)) {
            return;
        }
        collectFields(clazz.getSuperclass(), out);
        Field[] fields = clazz.getDeclaredFields();
        for (int i = 0; i < fields.length; i++) {
            int modifiers = fields[i].getModifiers();
            if ((modifiers & 0x0008) != 0 || (modifiers & 0x0080) != 0) {
                continue;
            }
            out.add(fields[i]);
        }
    }
}
