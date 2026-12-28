package java.lang.invoke;

import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;

/** Objects of an interface whose one method calls a handle. A JDK makes a class for each. */
final class InterfaceObjects implements InvocationHandler {
    final Class<?> type;
    final MethodHandle target;
    private final String name;
    private final Object[] first;

    private InterfaceObjects(Class<?> type, String name, MethodHandle target, Object[] first) {
        this.type = type;
        this.name = name;
        this.target = target;
        this.first = first;
    }

    /** The handle gets the <code>first</code> arguments before those of a call. */
    static Object make(
            ClassLoader loader, Class<?> type, Class<?>[] interfaces, String name, MethodHandle target, Object... first) {
        return Proxy.newProxyInstance(
                loader, interfaces, new InterfaceObjects(type, name, target, first));
    }

    /** What is behind an object that {@link #make} gave, or null. */
    static InterfaceObjects behind(Object object) {
        return Proxy.isProxyClass(object.getClass()) && Proxy.getInvocationHandler(object) instanceof InterfaceObjects made
                ? made
                : null;
    }

    @Override
    public Object invoke(Object proxy, Method method, Object[] args) throws Throwable {
        int count = args == null ? 0 : args.length;
        if (method.getDeclaringClass() == Object.class) {
            return switch (method.getName()) {
                case "equals" -> proxy == args[0];
                case "hashCode" -> System.identityHashCode(proxy);
                default -> type.getName() + "$$Lambda@" + Integer.toHexString(System.identityHashCode(proxy));
            };
        }
        if (!method.getName().equals(name) || count != target.type().parameterCount() - first.length) {
            if (method.isDefault()) {
                return InvocationHandler.invokeDefault(proxy, method, args);
            }
            throw new AbstractMethodError(method.toString());
        }
        var all = new Object[first.length + count];
        System.arraycopy(first, 0, all, 0, first.length);
        if (count > 0) {
            System.arraycopy(args, 0, all, first.length, count);
        }
        return target.call(all);
    }
}
