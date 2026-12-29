package java.io;

import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.lang.reflect.Proxy;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.ArrayList;

/**
 * The public descriptor surface of ObjectStreamClass. Spacebound's
 * serialization format does not use the JDK's class-descriptor machinery, but
 * the descriptor's metadata queries match the JDK, including the default
 * serialVersionUID of the Java Object Serialization Specification.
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

    /** Hook flags recorded by the compiler for this class itself. */
    private static int serializationOwnHooks(Class<?> type) {
        return 0;
    }

    private static long declaredSUID(Class<?> cl) {
        try {
            Field field = cl.getDeclaredField("serialVersionUID");
            int mask = Modifier.STATIC | Modifier.FINAL;
            if ((field.getModifiers() & mask) == mask) {
                field.setAccessible(true);
                return field.getLong(null);
            }
        } catch (Exception ignored) {
            // Fall through to the default computation, like the JDK.
        }
        return Long.MIN_VALUE;
    }

    private static int compareStrings(String a, String b) {
        return a.compareTo(b);
    }

    private static String methodSignature(Class<?>[] parameters, Class<?> returns) {
        StringBuilder out = new StringBuilder();
        out.append('(');
        for (int i = 0; i < parameters.length; i++) {
            out.append(parameters[i].descriptorString());
        }
        out.append(')');
        out.append(returns.descriptorString());
        return out.toString();
    }

    private static long defaultSUID(Class<?> cl) {
        if (!Serializable.class.isAssignableFrom(cl) || Proxy.isProxyClass(cl)) {
            return 0L;
        }
        try {
            ByteArrayOutputStream bytes = new ByteArrayOutputStream();
            DataOutputStream data = new DataOutputStream(bytes);
            data.writeUTF(cl.getName());

            int classMods = cl.getModifiers()
                    & (Modifier.PUBLIC | Modifier.FINAL | Modifier.INTERFACE | Modifier.ABSTRACT);
            Method[] methods = cl.getDeclaredMethods();
            if ((classMods & Modifier.INTERFACE) != 0) {
                classMods = methods.length > 0 ? classMods | Modifier.ABSTRACT : classMods & ~Modifier.ABSTRACT;
            }
            data.writeInt(classMods);

            if (!cl.isArray()) {
                Class<?>[] interfaces = cl.getInterfaces();
                String[] names = new String[interfaces.length];
                for (int i = 0; i < interfaces.length; i++) {
                    names[i] = interfaces[i].getName();
                }
                for (int i = 1; i < names.length; i++) {
                    String value = names[i];
                    int j = i - 1;
                    while (j >= 0 && compareStrings(names[j], value) > 0) {
                        names[j + 1] = names[j];
                        j--;
                    }
                    names[j + 1] = value;
                }
                for (int i = 0; i < names.length; i++) {
                    data.writeUTF(names[i]);
                }
            }

            Field[] fields = cl.getDeclaredFields();
            int[] order = new int[fields.length];
            for (int i = 0; i < order.length; i++) {
                order[i] = i;
            }
            String[] fieldNames = new String[fields.length];
            for (int i = 0; i < fields.length; i++) {
                fieldNames[i] = fields[i].getName();
            }
            for (int i = 1; i < order.length; i++) {
                int value = order[i];
                int j = i - 1;
                while (j >= 0 && compareStrings(fieldNames[order[j]], fieldNames[value]) > 0) {
                    order[j + 1] = order[j];
                    j--;
                }
                order[j + 1] = value;
            }
            int fieldMask = Modifier.PUBLIC | Modifier.PRIVATE | Modifier.PROTECTED | Modifier.STATIC
                    | Modifier.FINAL | Modifier.VOLATILE | Modifier.TRANSIENT;
            for (int i = 0; i < order.length; i++) {
                Field field = fields[order[i]];
                int mods = field.getModifiers() & fieldMask;
                if (((mods & Modifier.PRIVATE) == 0)
                        || ((mods & (Modifier.STATIC | Modifier.TRANSIENT)) == 0)) {
                    data.writeUTF(field.getName());
                    data.writeInt(mods);
                    data.writeUTF(field.getType().descriptorString());
                }
            }

            if ((serializationOwnHooks(cl) & 256) != 0) {
                data.writeUTF("<clinit>");
                data.writeInt(Modifier.STATIC);
                data.writeUTF("()V");
            }

            int methodMask = Modifier.PUBLIC | Modifier.PRIVATE | Modifier.PROTECTED | Modifier.STATIC
                    | Modifier.FINAL | Modifier.SYNCHRONIZED | Modifier.NATIVE | Modifier.ABSTRACT
                    | Modifier.STRICT;

            Constructor<?>[] constructors = cl.getDeclaredConstructors();
            String[] constructorSigs = new String[constructors.length];
            for (int i = 0; i < constructors.length; i++) {
                constructorSigs[i] = methodSignature(constructors[i].getParameterTypes(), void.class);
            }
            for (int i = 1; i < constructorSigs.length; i++) {
                String value = constructorSigs[i];
                Constructor<?> valueCons = constructors[i];
                int j = i - 1;
                while (j >= 0 && compareStrings(constructorSigs[j], value) > 0) {
                    constructorSigs[j + 1] = constructorSigs[j];
                    constructors[j + 1] = constructors[j];
                    j--;
                }
                constructorSigs[j + 1] = value;
                constructors[j + 1] = valueCons;
            }
            for (int i = 0; i < constructors.length; i++) {
                int mods = constructors[i].getModifiers() & methodMask;
                if ((mods & Modifier.PRIVATE) == 0) {
                    data.writeUTF("<init>");
                    data.writeInt(mods);
                    data.writeUTF(constructorSigs[i].replace('/', '.'));
                }
            }

            String[] methodSigs = new String[methods.length];
            for (int i = 0; i < methods.length; i++) {
                methodSigs[i] = methodSignature(methods[i].getParameterTypes(), methods[i].getReturnType());
            }
            for (int i = 1; i < methods.length; i++) {
                Method valueMethod = methods[i];
                String valueName = valueMethod.getName();
                String valueSig = methodSigs[i];
                int j = i - 1;
                while (j >= 0) {
                    int cmp = compareStrings(methods[j].getName(), valueName);
                    if (cmp == 0) {
                        cmp = compareStrings(methodSigs[j], valueSig);
                    }
                    if (cmp <= 0) {
                        break;
                    }
                    methods[j + 1] = methods[j];
                    methodSigs[j + 1] = methodSigs[j];
                    j--;
                }
                methods[j + 1] = valueMethod;
                methodSigs[j + 1] = valueSig;
            }
            for (int i = 0; i < methods.length; i++) {
                int mods = methods[i].getModifiers() & methodMask;
                if ((mods & Modifier.PRIVATE) == 0) {
                    data.writeUTF(methods[i].getName());
                    data.writeInt(mods);
                    data.writeUTF(methodSigs[i].replace('/', '.'));
                }
            }

            data.flush();
            byte[] digest = MessageDigest.getInstance("SHA-1").digest(bytes.toByteArray());
            long hash = 0;
            for (int i = Math.min(digest.length, 8) - 1; i >= 0; i--) {
                hash = (hash << 8) | (digest[i] & 0xFF);
            }
            return hash;
        } catch (IOException e) {
            throw new InternalError(e);
        } catch (NoSuchAlgorithmException e) {
            throw new SecurityException(e.getMessage());
        }
    }

    public long getSerialVersionUID() {
        if (type.isEnum()) {
            return 0L;
        }
        long explicit = declaredSUID(type);
        if (explicit != Long.MIN_VALUE) {
            return explicit;
        }
        return defaultSUID(type);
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
        return getName() + ": static final long serialVersionUID = " + getSerialVersionUID() + "L;";
    }
}
