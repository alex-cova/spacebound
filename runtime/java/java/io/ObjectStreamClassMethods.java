package java.io;

import java.lang.reflect.Field;
import java.lang.reflect.Modifier;
import java.lang.reflect.Proxy;

/** Methods of <code>ObjectStreamClass</code>. See the README of these sources. */
final class ObjectStreamClassMethods {
    private ObjectStreamClassMethods() {}

    static void initNative() {}

    static long computeDefaultSUID(Class<?> type) {
        return Serializable.class.isAssignableFrom(type) && !Proxy.isProxyClass(type) ? numberOfMembers(type) : 0;
    }

    /** The number of a class that declares none. It depends on members that the program may not have. */
    private static native long numberOfMembers(Class<?> type);

    static Long getDeclaredSUID(Class<?> type) {
        long known = numberOfBuiltin(type);
        if (known != 0) {
            return known;
        }
        try {
            Field field = type.getDeclaredField("serialVersionUID");
            int wanted = Modifier.STATIC | Modifier.FINAL;
            if ((field.getModifiers() & wanted) == wanted) {
                field.setAccessible(true);
                return field.getLong(null);
            }
        } catch (Exception e) {
            // The class has none.
        }
        return null;
    }

    static ObjectStreamField[] getDefaultSerialFields(Class<?> type) {
        Field value = onlyField(type);
        if (value != null) {
            return new ObjectStreamField[] {new ObjectStreamField(value, false, true)};
        }
        if (type == Throwable.class) {
            return new ObjectStreamField[] {
                new ObjectStreamField("cause", Throwable.class), new ObjectStreamField("detailMessage", String.class),
                new ObjectStreamField("stackTrace", StackTraceElement[].class),
                new ObjectStreamField("suppressedExceptions", java.util.List.class)
            };
        }
        Field[] fields = type.getDeclaredFields();
        ObjectStreamField[] serial = new ObjectStreamField[fields.length];
        int count = 0;
        for (Field field : fields) {
            if ((field.getModifiers() & (Modifier.STATIC | Modifier.TRANSIENT)) == 0) {
                serial[count++] = new ObjectStreamField(field, false, true);
            }
        }
        return count == 0 ? ObjectStreamClass.NO_FIELDS : java.util.Arrays.copyOf(serial, count);
    }

    /** What a class that the runtime has in C declares, or 0 for another one. */
    private static native long numberOfBuiltin(Class<?> type);

    /** The field of an <code>Integer</code> and the like, or of a proxy, or null. */
    private static native Field onlyField(Class<?> type);
}
