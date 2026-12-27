package java.io;

import java.lang.reflect.Array;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Hashtable;
import java.util.IdentityHashMap;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.LinkedList;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.TreeSet;
import java.util.Vector;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.CopyOnWriteArraySet;

/**
 * Reader for the basic format written by Spacebound's ObjectOutputStream.
 * Streams in the JVM's serialization protocol are rejected with
 * StreamCorruptedException; the wire format is intentionally an explicit
 * documented divergence in beta-subset-v11.md.
 */
public class ObjectInputStream extends InputStream {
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

    private final PushbackInputStream pushback;
    private final DataInputStream data;
    private final ArrayList<Object> handles = new ArrayList<>();
    private final ArrayList<Validation> validations = new ArrayList<>();
    private ObjectInputFilter filter;
    private int depth;
    private boolean closed;

    public ObjectInputStream(InputStream in) throws IOException {
        if (in == null) {
            throw new NullPointerException("in");
        }
        this.pushback = new PushbackInputStream(in, 1);
        this.data = new DataInputStream(pushback);
        int magic = this.data.readInt();
        if (magic != MAGIC) {
            throw new StreamCorruptedException(
                "invalid Spacebound serialization stream (JVM wire format is not supported)");
        }
    }

    public final Object readObject() throws IOException, ClassNotFoundException {
        if (closed) {
            throw new IOException("stream closed");
        }
        depth++;
        Object value;
        try {
            value = readAny();
        } finally {
            depth--;
        }
        if (depth == 0) {
            runValidations();
        }
        return value;
    }

    private void runValidations() throws InvalidObjectException {
        if (validations.isEmpty()) {
            return;
        }
        ArrayList<Validation> ordered = new ArrayList<>(validations);
        validations.clear();
        for (int i = 0; i < ordered.size(); i++) {
            int best = i;
            for (int j = i + 1; j < ordered.size(); j++) {
                if (ordered.get(j).priority > ordered.get(best).priority) {
                    best = j;
                }
            }
            Validation swap = ordered.get(i);
            ordered.set(i, ordered.get(best));
            ordered.set(best, swap);
        }
        for (Validation each : ordered) {
            each.callback.validateObject();
        }
    }

    private static final class Validation {
        final ObjectInputValidation callback;
        final int priority;

        Validation(ObjectInputValidation callback, int priority) {
            this.callback = callback;
            this.priority = priority;
        }
    }

    public Object readUnshared() throws IOException, ClassNotFoundException {
        return readObject();
    }

    public int read() throws IOException {
        ensureOpen();
        return data.read();
    }

    public int read(byte[] b) throws IOException {
        ensureOpen();
        return data.read(b);
    }

    public int read(byte[] b, int off, int len) throws IOException {
        ensureOpen();
        return data.read(b, off, len);
    }

    public final ObjectInputFilter getObjectInputFilter() {
        return filter;
    }

    public final void setObjectInputFilter(ObjectInputFilter value) {
        this.filter = value;
    }

    public int available() throws IOException { return data.available(); }
    public int skipBytes(int n) throws IOException { return data.skipBytes(n); }
    public boolean readBoolean() throws IOException { ensureOpen(); return data.readBoolean(); }
    public byte readByte() throws IOException { ensureOpen(); return data.readByte(); }
    public int readUnsignedByte() throws IOException { ensureOpen(); return data.readUnsignedByte(); }
    public short readShort() throws IOException { ensureOpen(); return data.readShort(); }
    public int readUnsignedShort() throws IOException { ensureOpen(); return data.readUnsignedShort(); }
    public char readChar() throws IOException { ensureOpen(); return data.readChar(); }
    public int readInt() throws IOException { ensureOpen(); return data.readInt(); }
    public long readLong() throws IOException { ensureOpen(); return data.readLong(); }
    public float readFloat() throws IOException { ensureOpen(); return data.readFloat(); }
    public double readDouble() throws IOException { ensureOpen(); return data.readDouble(); }
    public String readUTF() throws IOException { ensureOpen(); return data.readUTF(); }

    public void readFully(byte[] b) throws IOException {
        ensureOpen();
        data.readFully(b);
    }

    public void readFully(byte[] b, int off, int len) throws IOException {
        ensureOpen();
        data.readFully(b, off, len);
    }

    public void defaultReadObject() throws IOException, ClassNotFoundException {
        if (depth == 0) {
            throw new NotActiveException("not in call to readObject");
        }
        throw new UnsupportedOperationException(
                "ObjectInputStream.defaultReadObject is not supported by Spacebound's serialization format");
    }

    public GetField readFields() throws IOException, ClassNotFoundException {
        if (depth == 0) {
            throw new NotActiveException("not in call to readObject");
        }
        throw new UnsupportedOperationException(
                "ObjectInputStream.readFields is not supported by Spacebound's serialization format");
    }

    public void registerValidation(ObjectInputValidation obj, int prio)
            throws NotActiveException, InvalidObjectException {
        if (obj == null) {
            throw new NullPointerException();
        }
        if (depth == 0) {
            throw new NotActiveException("not in call to readObject");
        }
        validations.add(new Validation(obj, prio));
    }

    protected Object readObjectOverride() throws IOException, ClassNotFoundException {
        return null;
    }

    public String readLine() throws IOException {
        ensureOpen();
        int ch = data.read();
        if (ch < 0) {
            return null;
        }
        StringBuilder text = new StringBuilder();
        while (ch >= 0) {
            if (ch == '\n') {
                break;
            }
            if (ch == '\r') {
                int next = data.read();
                if (next >= 0 && next != '\n') {
                    pushback.unread(next);
                }
                break;
            }
            text.append((char) ch);
            ch = data.read();
        }
        return text.toString();
    }

    public abstract static class GetField {
        public abstract ObjectStreamClass getObjectStreamClass();

        public abstract boolean defaulted(String name) throws IOException;

        public abstract boolean get(String name, boolean val) throws IOException;

        public abstract byte get(String name, byte val) throws IOException;

        public abstract char get(String name, char val) throws IOException;

        public abstract short get(String name, short val) throws IOException;

        public abstract int get(String name, int val) throws IOException;

        public abstract long get(String name, long val) throws IOException;

        public abstract float get(String name, float val) throws IOException;

        public abstract double get(String name, double val) throws IOException;

        public abstract Object get(String name, Object val) throws IOException, ClassNotFoundException;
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

    private String readStringValue() throws IOException {
        int length = data.readInt();
        if (length < 0 || length > (1 << 20)) {
            throw new StreamCorruptedException("invalid string length " + length);
        }
        char[] chars = new char[length];
        for (int i = 0; i < length; i++) {
            chars[i] = data.readChar();
        }
        return new String(chars);
    }

    private Object handleAt(int id) throws IOException {
        if (id < 0 || id >= handles.size()) {
            throw new StreamCorruptedException("invalid handle " + id);
        }
        return handles.get(id);
    }

    private Object readAny() throws IOException, ClassNotFoundException {
        int tag = data.readByte();
        if (tag == NULL) {
            return null;
        }
        if (tag == RESET) {
            handles.clear();
            return readAny();
        }
        if (tag == REF) {
            return handleAt(data.readInt());
        }
        if (tag == STRING) {
            String value = readStringValue();
            handles.add(value);
            return value;
        }
        if (tag == INT) {
            Integer value = Integer.valueOf(data.readInt());
            handles.add(value);
            return value;
        }
        if (tag == LONG) {
            Long value = Long.valueOf(data.readLong());
            handles.add(value);
            return value;
        }
        if (tag == BOOLEAN) {
            Boolean value = Boolean.valueOf(data.readBoolean());
            handles.add(value);
            return value;
        }
        if (tag == BYTE) {
            Byte value = Byte.valueOf(data.readByte());
            handles.add(value);
            return value;
        }
        if (tag == SHORT) {
            Short value = Short.valueOf(data.readShort());
            handles.add(value);
            return value;
        }
        if (tag == CHAR) {
            Character value = Character.valueOf(data.readChar());
            handles.add(value);
            return value;
        }
        if (tag == FLOAT) {
            Float value = Float.valueOf(data.readFloat());
            handles.add(value);
            return value;
        }
        if (tag == DOUBLE) {
            Double value = Double.valueOf(data.readDouble());
            handles.add(value);
            return value;
        }
        if (tag == BYTE_ARRAY) {
            int length = readLength();
            byte[] array = new byte[length];
            handles.add(array);
            data.readFully(array);
            return array;
        }
        if (tag == BOOLEAN_ARRAY) {
            int length = readLength();
            boolean[] array = new boolean[length];
            handles.add(array);
            for (int i = 0; i < length; i++) {
                array[i] = data.readBoolean();
            }
            return array;
        }
        if (tag == CHAR_ARRAY) {
            int length = readLength();
            char[] array = new char[length];
            handles.add(array);
            for (int i = 0; i < length; i++) {
                array[i] = data.readChar();
            }
            return array;
        }
        if (tag == SHORT_ARRAY) {
            int length = readLength();
            short[] array = new short[length];
            handles.add(array);
            for (int i = 0; i < length; i++) {
                array[i] = data.readShort();
            }
            return array;
        }
        if (tag == INT_ARRAY) {
            int length = readLength();
            int[] array = new int[length];
            handles.add(array);
            for (int i = 0; i < length; i++) {
                array[i] = data.readInt();
            }
            return array;
        }
        if (tag == LONG_ARRAY) {
            int length = readLength();
            long[] array = new long[length];
            handles.add(array);
            for (int i = 0; i < length; i++) {
                array[i] = data.readLong();
            }
            return array;
        }
        if (tag == FLOAT_ARRAY) {
            int length = readLength();
            float[] array = new float[length];
            handles.add(array);
            for (int i = 0; i < length; i++) {
                array[i] = data.readFloat();
            }
            return array;
        }
        if (tag == DOUBLE_ARRAY) {
            int length = readLength();
            double[] array = new double[length];
            handles.add(array);
            for (int i = 0; i < length; i++) {
                array[i] = data.readDouble();
            }
            return array;
        }
        if (tag == OBJECT_ARRAY) {
            String componentName = readStringValue();
            int length = readLength();
            Class<?> component = Class.forName(componentName);
            Object array = Array.newInstance(component, length);
            handles.add(array);
            for (int i = 0; i < length; i++) {
                Array.set(array, i, readAny());
            }
            return array;
        }
        if (tag == LIST) {
            String className = readStringValue();
            int length = readLength();
            List<Object> list = newList(className);
            handles.add(list);
            for (int i = 0; i < length; i++) {
                list.add(readAny());
            }
            return list;
        }
        if (tag == SET) {
            String className = readStringValue();
            int length = readLength();
            Set<Object> set = newSet(className);
            handles.add(set);
            for (int i = 0; i < length; i++) {
                set.add(readAny());
            }
            return set;
        }
        if (tag == MAP) {
            String className = readStringValue();
            int length = readLength();
            Map<Object, Object> map = newMap(className);
            handles.add(map);
            for (int i = 0; i < length; i++) {
                Object key = readAny();
                Object value = readAny();
                map.put(key, value);
            }
            return map;
        }
        if (tag == ENUM) {
            String className = readStringValue();
            String name = readStringValue();
            Class<?> clazz = Class.forName(className);
            @SuppressWarnings({"unchecked", "rawtypes"})
            Object value = Enum.valueOf((Class) clazz, name);
            handles.add(value);
            return value;
        }
        if (tag == OBJECT) {
            String className = readStringValue();
            Class<?> clazz = Class.forName(className);
            if (!Serializable.class.isAssignableFrom(clazz)) {
                throw new InvalidClassException(className, "class invalid for deserialization");
            }
            Object value = newInstance(clazz);
            handles.add(value);
            int count = readLength();
            for (int i = 0; i < count; i++) {
                String declaringName = readStringValue();
                String fieldName = readStringValue();
                Object fieldValue = readAny();
                Class<?> declaring = Class.forName(declaringName);
                try {
                    Field field = declaring.getDeclaredField(fieldName);
                    field.setAccessible(true);
                    field.set(value, fieldValue);
                } catch (Exception e) {
                    throw new IOException("cannot deserialize field " + declaringName + "." + fieldName + ": " + e);
                }
            }
            return value;
        }
        throw new StreamCorruptedException("unknown serialization tag " + tag);
    }

    private int readLength() throws IOException {
        int length = data.readInt();
        if (length < 0 || length > (1 << 28)) {
            throw new StreamCorruptedException("invalid length " + length);
        }
        return length;
    }

    private static Object allocateInstance(Class<?> clazz) {
        return null;
    }

    private static Object newInstance(Class<?> clazz) throws IOException {
        try {
            Constructor<?> constructor = clazz.getDeclaredConstructor();
            constructor.setAccessible(true);
            return constructor.newInstance();
        } catch (Exception e) {
            Object made = allocateInstance(clazz);
            if (made != null) {
                return made;
            }
            throw new InvalidClassException(clazz.getName(), "cannot create instance: " + e);
        }
    }

    private static List<Object> newList(String className) throws IOException {
        if (className.equals("java.util.ArrayList")) return new ArrayList<>();
        if (className.equals("java.util.LinkedList")) return new LinkedList<>();
        if (className.equals("java.util.Vector")) return new Vector<>();
        if (className.equals("java.util.Stack")) return new java.util.Stack<>();
        if (className.equals("java.util.concurrent.CopyOnWriteArrayList")) return new CopyOnWriteArrayList<>();
        unknownCollection(className);
        return null;
    }

    private static Set<Object> newSet(String className) throws IOException {
        if (className.equals("java.util.HashSet")) return new HashSet<>();
        if (className.equals("java.util.LinkedHashSet")) return new LinkedHashSet<>();
        if (className.equals("java.util.TreeSet")) return new TreeSet<>();
        if (className.equals("java.util.concurrent.CopyOnWriteArraySet")) return new CopyOnWriteArraySet<>();
        unknownCollection(className);
        return null;
    }

    private static Map<Object, Object> newMap(String className) throws IOException {
        if (className.equals("java.util.HashMap")) return new HashMap<>();
        if (className.equals("java.util.LinkedHashMap")) return new LinkedHashMap<>();
        if (className.equals("java.util.TreeMap")) return new TreeMap<>();
        if (className.equals("java.util.Hashtable")) return new Hashtable<>();
        if (className.equals("java.util.IdentityHashMap")) return new IdentityHashMap<>();
        if (className.equals("java.util.concurrent.ConcurrentHashMap")) return new ConcurrentHashMap<>();
        unknownCollection(className);
        return null;
    }

    private static void unknownCollection(String className) throws IOException {
        throw new InvalidClassException(className, "collection class is not supported by Spacebound serialization");
    }
}
