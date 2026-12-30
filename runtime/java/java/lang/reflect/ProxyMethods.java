package java.lang.reflect;

import java.lang.annotation.Annotation;

/** Methods of <code>Proxy</code> that the runtime does not have. See the README of these sources. */
final class ProxyMethods {
    static InvocationHandler getInvocationHandler(Object proxy) {
        InvocationHandler handler = handlerOf(proxy);
        // The annotations of the runtime are proxies without one.
        return handler == null && proxy instanceof Annotation ? new AnnotationHandler(proxy) : handler;
    }

    private static native InvocationHandler handlerOf(Object proxy);

    private static final class AnnotationHandler implements InvocationHandler {
        private final Object annotation;

        AnnotationHandler(Object annotation) {
            this.annotation = annotation;
        }

        @Override
        public Object invoke(Object proxy, Method method, Object[] args) throws Throwable {
            // Annotation types need not be public.
            method.setAccessible(true);
            return method.invoke(annotation, args);
        }
    }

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
