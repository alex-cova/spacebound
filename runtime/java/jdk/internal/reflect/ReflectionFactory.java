package jdk.internal.reflect;

import java.io.Externalizable;
import java.io.ObjectInputStream;
import java.io.ObjectOutputStream;
import java.io.OptionalDataException;
import java.io.Serializable;
import java.lang.invoke.MethodHandle;
import java.lang.invoke.MethodHandles;
import java.lang.reflect.Constructor;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.lang.reflect.Proxy;
import java.security.PrivilegedAction;

/**
 * What object streams, and libraries through <code>sun.reflect.ReflectionFactory</code>, ask reflection for. The JDK's
 * own class writes a class file for each constructor. See the README of these sources.
 */
public class ReflectionFactory {
    private static final ReflectionFactory INSTANCE = new ReflectionFactory();

    private ReflectionFactory() {}

    public static final class GetReflectionFactoryAction implements PrivilegedAction<ReflectionFactory> {
        @Override
        public ReflectionFactory run() {
            return getReflectionFactory();
        }
    }

    public static ReflectionFactory getReflectionFactory() {
        return INSTANCE;
    }

    /** A constructor that makes an object of <code>type</code>, but only runs <code>called</code> of a superclass. */
    public final Constructor<?> newConstructorForSerialization(Class<?> type, Constructor<?> called) {
        if (called.getDeclaringClass() == type) {
            called.setAccessible(true);
            return called;
        }
        return partialConstructor(type, called);
    }

    /** One that runs the constructor of the first superclass that is not serializable, or null without such a one. */
    public final Constructor<?> newConstructorForSerialization(Class<?> type) {
        if (Proxy.isProxyClass(type)) {
            // The runtime does not list the constructors of Proxy.
            try {
                return partialConstructor(type, Object.class.getDeclaredConstructor());
            } catch (NoSuchMethodException e) {
                throw new InternalError(e);
            }
        }
        Class<?> parent = type;
        while (Serializable.class.isAssignableFrom(parent)) {
            Class<?> last = parent;
            parent = parent.getSuperclass();
            if (parent == null || !hasUsableConstructor(last)) {
                return null;
            }
        }
        Constructor<?> called;
        try {
            called = parent.getDeclaredConstructor();
        } catch (NoSuchMethodException e) {
            return null;
        }
        return isUsable(called.getModifiers(), type, parent) ? partialConstructor(type, called) : null;
    }

    private static boolean isUsable(int modifiers, Class<?> from, Class<?> owner) {
        return (modifiers & Modifier.PRIVATE) == 0
                && ((modifiers & (Modifier.PUBLIC | Modifier.PROTECTED)) != 0 || isSamePackage(from, owner));
    }

    private static boolean hasUsableConstructor(Class<?> type) {
        Class<?> parent = type.getSuperclass();
        if (!isSamePackage(type, parent) && (parent.getModifiers() & (Modifier.PUBLIC | Modifier.PROTECTED)) == 0) {
            return false;
        }
        for (Constructor<?> constructor : parent.getDeclaredConstructors()) {
            if (isUsable(constructor.getModifiers(), type, parent)) {
                return true;
            }
        }
        return isSamePackage(type, parent) && type.isNestmateOf(parent);
    }

    private static boolean isSamePackage(Class<?> a, Class<?> b) {
        return a.getClassLoader() == b.getClassLoader() && a.getPackageName().equals(b.getPackageName());
    }

    private static native Constructor<?> partialConstructor(Class<?> type, Constructor<?> called);

    public final Constructor<?> newConstructorForExternalization(Class<?> type) {
        if (!Externalizable.class.isAssignableFrom(type)) {
            return null;
        }
        try {
            Constructor<?> constructor = type.getConstructor();
            constructor.setAccessible(true);
            return constructor;
        } catch (NoSuchMethodException e) {
            return null;
        }
    }

    public final MethodHandle readObjectForSerialization(Class<?> type) {
        return privateMethod(type, "readObject", ObjectInputStream.class);
    }

    public final MethodHandle readObjectNoDataForSerialization(Class<?> type) {
        return privateMethod(type, "readObjectNoData");
    }

    public final MethodHandle writeObjectForSerialization(Class<?> type) {
        return privateMethod(type, "writeObject", ObjectOutputStream.class);
    }

    private static MethodHandle privateMethod(Class<?> type, String name, Class<?>... parameters) {
        if (!Serializable.class.isAssignableFrom(type)) {
            return null;
        }
        try {
            Method method = type.getDeclaredMethod(name, parameters);
            int modifiers = method.getModifiers();
            return method.getReturnType() == Void.TYPE && Modifier.isPrivate(modifiers) && !Modifier.isStatic(modifiers)
                    ? handle(method) : null;
        } catch (NoSuchMethodException e) {
            return null;
        }
    }

    public final MethodHandle writeReplaceForSerialization(Class<?> type) {
        return replacement(type, "writeReplace");
    }

    public final MethodHandle readResolveForSerialization(Class<?> type) {
        return replacement(type, "readResolve");
    }

    private static MethodHandle replacement(Class<?> type, String name) {
        if (!Serializable.class.isAssignableFrom(type)) {
            return null;
        }
        for (Class<?> owner = type; owner != null; owner = owner.getSuperclass()) {
            Method method;
            try {
                method = owner.getDeclaredMethod(name);
            } catch (NoSuchMethodException e) {
                continue;
            }
            int modifiers = method.getModifiers();
            boolean isUsable = owner == type || isUsable(modifiers, type, owner);
            return method.getReturnType() == Object.class && isUsable
                    && (modifiers & (Modifier.STATIC | Modifier.ABSTRACT)) == 0 ? handle(method) : null;
        }
        return null;
    }

    private static MethodHandle handle(Method method) {
        method.setAccessible(true);
        try {
            return MethodHandles.lookup().unreflect(method);
        } catch (IllegalAccessException e) {
            throw new InternalError(e);
        }
    }

    public final boolean hasStaticInitializerForSerialization(Class<?> type) {
        return hasStaticInitializer(type);
    }

    private static native boolean hasStaticInitializer(Class<?> type);

    public final Constructor<OptionalDataException> newOptionalDataExceptionForSerialization() {
        try {
            Constructor<OptionalDataException> constructor =
                    OptionalDataException.class.getDeclaredConstructor(Boolean.TYPE);
            constructor.setAccessible(true);
            return constructor;
        } catch (NoSuchMethodException e) {
            throw new InternalError("Constructor not found", e);
        }
    }

    /** Another object for the method, so that making it accessible changes only that one. */
    public Method leafCopyMethod(Method method) {
        for (Method each : method.getDeclaringClass().getDeclaredMethods()) {
            if (each.equals(method)) {
                return each;
            }
        }
        throw new InternalError(method.toString());
    }
}
