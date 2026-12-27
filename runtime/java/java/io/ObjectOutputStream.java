package java.io;

import java.lang.reflect.Field;
import java.lang.reflect.RecordComponent;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.SortedMap;
import java.util.SortedSet;

/**
 * Spacebound's object serializer. The wire format is documented as
 * Spacebound-specific: round-trips inside one compiled image are supported
 * for the ObjectRoundTrip surface and for serializable classes with the
 * standard hooks (writeObject/readObject, writeReplace/readResolve,
 * Externalizable and records), while streams written by a JVM are rejected.
 */
public class ObjectOutputStream extends OutputStream implements ObjectOutput {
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
    private static final int RECORD = 26;
    private static final int CLASS = 27;
    private static final int THROWABLE = 28;

    private final DataOutputStream data;
    private final ArrayList<Object> handles = new ArrayList<>();
    private final ArrayList<Class<?>> activeClasses = new ArrayList<>();
    private final ArrayList<Object> activeObjects = new ArrayList<>();
    private PutFieldImpl pendingFields;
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
            writeAny(obj, true);
        } finally {
            depth--;
        }
    }

    public PutField putFields() throws IOException {
        if (activeClasses.isEmpty()) {
            throw new NotActiveException("not in call to writeObject");
        }
        PutFieldImpl fields = new PutFieldImpl(activeClasses.get(activeClasses.size() - 1));
        pendingFields = fields;
        return fields;
    }

    public void writeFields() throws IOException {
        if (activeClasses.isEmpty()) {
            throw new NotActiveException("not in call to writeObject");
        }
        if (pendingFields == null) {
            throw new NotActiveException("putFields was not called");
        }
        PutFieldImpl fields = pendingFields;
        pendingFields = null;
        fields.writeTo(this);
    }

    private void writeFieldsFrom(PutFieldImpl fields) throws IOException {
        if (activeClasses.isEmpty()) {
            throw new NotActiveException("not in call to writeObject");
        }
        fields.writeTo(this);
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
        if (activeClasses.isEmpty()) {
            throw new NotActiveException("not in call to writeObject");
        }
        int last = activeClasses.size() - 1;
        writeDefaultFields(activeClasses.get(last), activeObjects.get(last));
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

    /** Hook flags recorded by the compiler for this class itself. */
    private static int serializationOwnHooks(Class<?> type) {
        return 0;
    }

    /** Invokes a serialization hook on `obj`; see the runtime implementation. */
    private static Object invokeSerializationHook(
            Class<?> type, Object obj, int hook, Object arg) {
        return null;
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

    private static Class<?> findHookOwner(Class<?> clazz, int flag) {
        for (Class<?> c = clazz; c != null; c = c.getSuperclass()) {
            if ((serializationOwnHooks(c) & flag) != 0) {
                return c;
            }
        }
        return null;
    }

    private static void checkSupported(Object value, Class<?> clazz) throws IOException {
        String name = clazz.getName();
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

    private static final class PersistentField {
        final String name;
        final Object defaultValue;

        PersistentField(String name, Object defaultValue) {
            this.name = name;
            this.defaultValue = defaultValue;
        }
    }

    private static Object defaultForType(Class<?> type) {
        String name = type.getName();
        if (name.equals("boolean")) return Boolean.FALSE;
        if (name.equals("byte")) return Byte.valueOf((byte) 0);
        if (name.equals("char")) return Character.valueOf('\u0000');
        if (name.equals("short")) return Short.valueOf((short) 0);
        if (name.equals("int")) return Integer.valueOf(0);
        if (name.equals("long")) return Long.valueOf(0L);
        if (name.equals("float")) return Float.valueOf(0.0f);
        if (name.equals("double")) return Double.valueOf(0.0d);
        return null;
    }

    private static PersistentField[] serialPersistentFields(Class<?> declaring) {
        try {
            Field field = declaring.getDeclaredField("serialPersistentFields");
            field.setAccessible(true);
            Object value = field.get(null);
            if (!(value instanceof ObjectStreamField[])) {
                return null;
            }
            ObjectStreamField[] source = (ObjectStreamField[]) value;
            PersistentField[] fields = new PersistentField[source.length];
            for (int i = 0; i < source.length; i++) {
                fields[i] = new PersistentField(source[i].getName(), defaultForType(source[i].getType()));
            }
            return fields;
        } catch (NoSuchFieldException e) {
            return null;
        } catch (Exception e) {
            throw new RuntimeException(e);
        }
    }

    private class PutFieldImpl extends PutField {
        private final Class<?> declaring;
        private final PersistentField[] schema;
        private final HashMap<String, Object> values = new HashMap<>();

        PutFieldImpl(Class<?> declaring) {
            this.declaring = declaring;
            PersistentField[] persistent = serialPersistentFields(declaring);
            if (persistent != null) {
                this.schema = persistent;
            } else {
                Field[] fields = declaredSerializableFields(declaring);
                this.schema = new PersistentField[fields.length];
                for (int i = 0; i < fields.length; i++) {
                    this.schema[i] = new PersistentField(fields[i].getName(), null);
                }
            }
        }

        private boolean has(String name) {
            for (int i = 0; i < schema.length; i++) {
                if (schema[i].name.equals(name)) {
                    return true;
                }
            }
            return false;
        }

        private void putValue(String name, Object value) {
            if (!has(name)) {
                throw new IllegalArgumentException("no such field " + name + " with type of put");
            }
            values.put(name, value);
        }

        public void put(String name, boolean val) { putValue(name, Boolean.valueOf(val)); }
        public void put(String name, byte val) { putValue(name, Byte.valueOf(val)); }
        public void put(String name, char val) { putValue(name, Character.valueOf(val)); }
        public void put(String name, short val) { putValue(name, Short.valueOf(val)); }
        public void put(String name, int val) { putValue(name, Integer.valueOf(val)); }
        public void put(String name, long val) { putValue(name, Long.valueOf(val)); }
        public void put(String name, float val) { putValue(name, Float.valueOf(val)); }
        public void put(String name, double val) { putValue(name, Double.valueOf(val)); }
        public void put(String name, Object val) { putValue(name, val); }

        public void write(ObjectOutput output) throws IOException {
            if (output != ObjectOutputStream.this) {
                throw new IOException("PutField can only write to its own stream");
            }
            writeTo(ObjectOutputStream.this);
        }

        void writeTo(ObjectOutputStream out) throws IOException {
            out.data.writeInt(schema.length);
            for (int i = 0; i < schema.length; i++) {
                String name = schema[i].name;
                Object value = values.containsKey(name) ? values.get(name) : schema[i].defaultValue;
                out.writeStringValue(declaring.getName());
                out.writeStringValue(name);
                out.writeAny(value, true);
            }
        }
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

    private void writeAny(Object value, boolean allowReplace) throws IOException {
        if (value == null) {
            data.writeByte(NULL);
            return;
        }
        if (allowReplace) {
            Class<?> owner = findHookOwner(value.getClass(), 8);
            if (owner != null) {
                Object replaced = invokeSerializationHook(owner, value, 4, null);
                if (replaced == null) {
                    data.writeByte(NULL);
                    return;
                }
                if (replaced != value) {
                    writeAny(replaced, false);
                    return;
                }
            }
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
        if (value instanceof Class) {
            data.writeByte(CLASS);
            writeStringValue(((Class<?>) value).getName());
            return;
        }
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
                writeAny(array[i], true);
            }
            return;
        }

        Class<?> clazz = value.getClass();
        String name = clazz.getName();
        checkSupported(value, clazz);
        if (value instanceof List && isBuiltInCollection(name)) {
            List<?> list = (List<?>) value;
            data.writeByte(LIST);
            writeStringValue(name);
            data.writeInt(list.size());
            for (int i = 0; i < list.size(); i++) {
                writeAny(list.get(i), true);
            }
            return;
        }
        if (value instanceof Set && isBuiltInCollection(name)) {
            Set<?> set = (Set<?>) value;
            data.writeByte(SET);
            writeStringValue(name);
            data.writeInt(set.size());
            for (Object each : set) {
                writeAny(each, true);
            }
            return;
        }
        if (value instanceof Map && isBuiltInCollection(name)) {
            Map<?, ?> map = (Map<?, ?>) value;
            data.writeByte(MAP);
            writeStringValue(name);
            data.writeInt(map.size());
            for (Map.Entry<?, ?> entry : map.entrySet()) {
                writeAny(entry.getKey(), true);
                writeAny(entry.getValue(), true);
            }
            return;
        }
        if (!(value instanceof Serializable)) {
            throw new NotSerializableException(name);
        }
        if (value instanceof Throwable) {
            writeThrowable((Throwable) value);
            return;
        }
        if ((serializationHooks(clazz) & 128) != 0) {
            writeRecord(value, clazz);
            return;
        }
        writeOrdinaryObject(value, clazz);
    }

    private static Field[] recordFields(Class<?> clazz) throws IOException {
        RecordComponent[] components = clazz.getRecordComponents();
        if (components == null) {
            throw new NotSerializableException(clazz.getName());
        }
        Field[] fields = new Field[components.length];
        for (int i = 0; i < components.length; i++) {
            try {
                fields[i] = clazz.getDeclaredField(components[i].getName());
                fields[i].setAccessible(true);
            } catch (Exception e) {
                throw new IOException("cannot access record component " + components[i].getName() + ": " + e);
            }
        }
        return fields;
    }

    private void writeRecord(Object value, Class<?> clazz) throws IOException {
        data.writeByte(RECORD);
        writeStringValue(clazz.getName());
        Field[] fields = recordFields(clazz);
        data.writeInt(fields.length);
        for (int i = 0; i < fields.length; i++) {
            try {
                writeAny(fields[i].get(value), true);
            } catch (Exception e) {
                throw new IOException("cannot serialize record component " + fields[i].getName() + ": " + e);
            }
        }
    }

    private void writeThrowable(Throwable value) throws IOException {
        Class<?> clazz = value.getClass();
        data.writeByte(THROWABLE);
        writeStringValue(clazz.getName());
        for (Class<?> c = clazz; c != null && !c.getName().equals("java.lang.Throwable"); c = c.getSuperclass()) {
            if (!Serializable.class.isAssignableFrom(c)) {
                break;
            }
            int own = serializationOwnHooks(c);
            if ((own & 1) != 0) {
                activeClasses.add(c);
                activeObjects.add(value);
                try {
                    invokeSerializationHook(c, value, 1, this);
                } finally {
                    activeClasses.remove(activeClasses.size() - 1);
                    activeObjects.remove(activeObjects.size() - 1);
                }
            } else {
                writeDefaultFields(c, value);
            }
        }
        writeAny(value.getMessage(), true);
        writeAny(value.getCause(), true);
        writeAny(value.getStackTrace(), true);
        writeAny(value.getSuppressed(), true);
    }

    private void writeOrdinaryObject(Object value, Class<?> clazz) throws IOException {
        data.writeByte(OBJECT);
        writeStringValue(clazz.getName());
        for (Class<?> c = clazz; c != null; c = c.getSuperclass()) {
            if (!Serializable.class.isAssignableFrom(c)) {
                break;
            }
            int own = serializationOwnHooks(c);
            if ((own & 64) != 0) {
                activeClasses.add(c);
                activeObjects.add(value);
                try {
                    invokeSerializationHook(c, value, 6, this);
                } finally {
                    activeClasses.remove(activeClasses.size() - 1);
                    activeObjects.remove(activeObjects.size() - 1);
                }
            } else if ((own & 1) != 0) {
                activeClasses.add(c);
                activeObjects.add(value);
                try {
                    invokeSerializationHook(c, value, 1, this);
                } finally {
                    activeClasses.remove(activeClasses.size() - 1);
                    activeObjects.remove(activeObjects.size() - 1);
                }
            } else {
                writeDefaultFields(c, value);
            }
        }
    }

    private static Field[] declaredSerializableFields(Class<?> declaring) {
        ArrayList<Field> fields = new ArrayList<>();
        Field[] declared = declaring.getDeclaredFields();
        for (int i = 0; i < declared.length; i++) {
            int modifiers = declared[i].getModifiers();
            if ((modifiers & 0x0008) != 0 || (modifiers & 0x0080) != 0) {
                continue;
            }
            fields.add(declared[i]);
        }
        for (int i = 1; i < fields.size(); i++) {
            Field value = fields.get(i);
            String key = value.getName();
            int j = i - 1;
            while (j >= 0 && fields.get(j).getName().compareTo(key) > 0) {
                fields.set(j + 1, fields.get(j));
                j--;
            }
            fields.set(j + 1, value);
        }
        return fields.toArray(new Field[0]);
    }

    private void writeDefaultFields(Class<?> declaring, Object obj) throws IOException {
        PersistentField[] persistent = serialPersistentFields(declaring);
        if (persistent != null) {
            data.writeInt(persistent.length);
            for (int i = 0; i < persistent.length; i++) {
                String name = persistent[i].name;
                Object value = persistent[i].defaultValue;
                try {
                    Field field = declaring.getDeclaredField(name);
                    field.setAccessible(true);
                    value = field.get(obj);
                } catch (NoSuchFieldException e) {
                    // A persistent field that has no actual counterpart is default.
                } catch (Exception e) {
                    throw new IOException("cannot serialize field " + name + ": " + e);
                }
                writeStringValue(declaring.getName());
                writeStringValue(name);
                writeAny(value, true);
            }
            return;
        }
        Field[] fields = declaredSerializableFields(declaring);
        data.writeInt(fields.length);
        for (int i = 0; i < fields.length; i++) {
            Field field = fields[i];
            writeStringValue(field.getDeclaringClass().getName());
            writeStringValue(field.getName());
            try {
                field.setAccessible(true);
                writeAny(field.get(obj), true);
            } catch (Exception e) {
                throw new IOException("cannot serialize field " + field + ": " + e);
            }
        }
    }
}
