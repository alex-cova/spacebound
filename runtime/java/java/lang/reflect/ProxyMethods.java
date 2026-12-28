package java.lang.reflect;

/** Methods of <code>Proxy</code> that the runtime does not have. See the README of these sources. */
final class ProxyMethods {
    static Object invokeDefault(Object proxy, Method method, Object[] args, Class<?> caller) throws Throwable {
        if (!Proxy.isProxyClass(proxy.getClass())) {
            throw new IllegalArgumentException("'proxy' is not a proxy instance");
        }
        if (!method.isDefault()) {
            throw new IllegalArgumentException("\"" + method + "\" is not a default method");
        }
        Class<?> type = method.getDeclaringClass();
        if (!type.isInstance(proxy)) {
            throw new IllegalArgumentException("\"" + type + "\" is not a proxy interface");
        }
        try {
            return MethodMethods.invokeExactly(method, proxy, args == null ? new Object[0] : args);
        } catch (InvocationTargetException e) {
            throw e.getCause();
        }
    }
}
