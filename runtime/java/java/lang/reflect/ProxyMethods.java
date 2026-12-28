package java.lang.reflect;

import java.lang.annotation.Annotation;
import sun.reflect.annotation.AnnotationHandlers;

/** Methods of <code>Proxy</code> that the runtime does not have. See the README of these sources. */
final class ProxyMethods {
    static InvocationHandler getInvocationHandler(Object proxy) {
        InvocationHandler handler = handler(proxy);
        // An annotation is a proxy too, and the runtime answers for it.
        return handler == null && proxy instanceof Annotation annotation
                ? AnnotationHandlers.handler(annotation) : handler;
    }

    /** Null for an annotation. */
    private static native InvocationHandler handler(Object proxy);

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
