package java.lang.invoke;

import java.lang.reflect.Method;
import java.lang.reflect.Modifier;

/** Objects of an interface with one method that call a handle. */
public class MethodHandleProxies {
    private MethodHandleProxies() {}

    public static <T> T asInterfaceInstance(final Class<T> intfc, final MethodHandle target) {
        if (!intfc.isInterface() || !Modifier.isPublic(intfc.getModifiers())) {
            throw new IllegalArgumentException("not a public interface: " + intfc.getName());
        }
        Method single = single(intfc);
        if (single == null) {
            throw new IllegalArgumentException("not a single-method interface: " + intfc.getName());
        }
        MethodType type = MethodType.methodType(single.getReturnType(), single.getParameterTypes());
        MethodHandle checked = target.asType(type);
        ClassLoader loader = intfc.getClassLoader();
        return intfc.cast(InterfaceObjects.make(
                loader == null ? ClassLoader.getSystemClassLoader() : loader, intfc, new Class<?>[] {intfc}, single.getName(), new Named(checked, target)));
    }

    /** Remembers the handle that a program gave. */
    private static final class Named extends MethodHandle {
        private final MethodHandle converted;
        private final MethodHandle given;

        Named(MethodHandle converted, MethodHandle given) {
            super(converted.type());
            this.converted = converted;
            this.given = given;
        }

        @Override
        Object call(Object[] args) throws Throwable {
            return converted.call(args);
        }
    }

    private static Method single(Class<?> type) {
        Method found = null;
        for (Method method : type.getMethods()) {
            if (!Modifier.isAbstract(method.getModifiers()) || isOfObject(method)) {
                continue;
            }
            if (found != null && !found.getName().equals(method.getName())) {
                return null;
            }
            found = method;
        }
        return found;
    }

    private static boolean isOfObject(Method method) {
        return switch (method.getName()) {
            case "toString" -> method.getReturnType() == String.class && method.getParameterCount() == 0;
            case "hashCode" -> method.getReturnType() == int.class && method.getParameterCount() == 0;
            case "equals" -> method.getReturnType() == boolean.class
                    && method.getParameterCount() == 1
                    && method.getParameterTypes()[0] == Object.class;
            default -> false;
        };
    }

    public static boolean isWrapperInstance(Object x) {
        return behind(x) != null;
    }

    private static InterfaceObjects behind(Object x) {
        InterfaceObjects behind = x == null ? null : InterfaceObjects.behind(x);
        return behind != null && behind.target instanceof Named ? behind : null;
    }

    private static InterfaceObjects checked(Object x) {
        InterfaceObjects behind = behind(x);
        if (behind == null) {
            throw new IllegalArgumentException("not a wrapper instance");
        }
        return behind;
    }

    public static MethodHandle wrapperInstanceTarget(Object x) {
        return ((Named) checked(x).target).given;
    }

    public static Class<?> wrapperInstanceType(Object x) {
        return checked(x).type;
    }
}
