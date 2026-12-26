package sun.reflect.misc;

import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;

/** The JDK's class calls the method from a class that it defines at run time. See the README of these sources. */
final class MethodUtilMethods {
    static Object invoke(Method method, Object object, Object[] arguments)
            throws InvocationTargetException, IllegalAccessException {
        return method.invoke(object, arguments);
    }
}
