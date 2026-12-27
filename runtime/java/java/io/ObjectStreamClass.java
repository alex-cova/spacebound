package java.io;

import java.lang.reflect.Field;
import java.lang.reflect.Modifier;
import java.util.ArrayList;

/**
 * The public descriptor surface of ObjectStreamClass. Spacebound's
 * serialization format does not use the JDK's class-descriptor machinery, so
 * lookup describes a class while the descriptor's stream-layout queries
 * report what this format does not support.
 */
public final class ObjectStreamClass implements Serializable {
    private static final long serialVersionUID = -6120832682080437368L;

    private final Class<?> type;

    private ObjectStreamClass(Class<?> type) {
        this.type = type;
    }

    public static ObjectStreamClass lookup(Class<?> type) {
        if (type == null) {
            throw new NullPointerException();
        }
        return Serializable.class.isAssignableFrom(type) ? new ObjectStreamClass(type) : null;
    }

    public static ObjectStreamClass lookupAny(Class<?> type) {
        if (type == null) {
            throw new NullPointerException();
        }
        return new ObjectStreamClass(type);
    }

    public String getName() {
        return type.getName();
    }

    public long getSerialVersionUID() {
        throw new UnsupportedOperationException(
                "ObjectStreamClass.getSerialVersionUID is not supported by Spacebound's serialization format");
    }

    public Class<?> forClass() {
        return type;
    }

    public ObjectStreamField[] getFields() {
        ArrayList<ObjectStreamField> out = new ArrayList<>();
        if (type != null) {
            for (Field field : type.getDeclaredFields()) {
                int modifiers = field.getModifiers();
                if ((modifiers & Modifier.STATIC) != 0 || (modifiers & Modifier.TRANSIENT) != 0) {
                    continue;
                }
                out.add(new ObjectStreamField(field.getName(), field.getType()));
            }
        }
        return out.toArray(new ObjectStreamField[0]);
    }

    public ObjectStreamField getField(String name) {
        if (name == null) {
            return null;
        }
        for (ObjectStreamField field : getFields()) {
            if (name.equals(field.getName())) {
                return field;
            }
        }
        return null;
    }

    @Override
    public String toString() {
        throw new UnsupportedOperationException(
                "ObjectStreamClass.toString is not supported by Spacebound's serialization format");
    }
}
