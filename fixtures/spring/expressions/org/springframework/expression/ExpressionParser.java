package org.springframework.expression;

import java.lang.reflect.Constructor;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.util.List;

/** Stands in for Spring's, which finds the methods that an expression names in the same way. */
public class ExpressionParser {
    /** Calls a method on an object, or a static one on a class. */
    public static Object call(Object target, String name, Object... arguments) throws Exception {
        Class<?> type = target instanceof Class<?> named ? named : target.getClass();
        for (Method method : type.getMethods()) {
            if (!method.getName().equals(name) || method.isBridge()) continue;
            Object[] actual = fit(method.getParameterTypes(), method.isVarArgs(), arguments);
            if (actual != null) return accessible(method, type).invoke(target, actual);
        }
        if (target instanceof Class<?>) return call(Class.class, target, name, arguments);
        return "no method " + name + " on " + type.getName();
    }

    private static Object call(Class<?> type, Object target, String name, Object... arguments) throws Exception {
        for (Method method : type.getMethods()) {
            if (method.getName().equals(name) && method.getParameterCount() == arguments.length) {
                return method.invoke(target, arguments);
            }
        }
        return "no method " + name;
    }

    /** Reads a property through its getter, or a static field of a class. */
    public static Object read(Object target, String name) throws Exception {
        if (target instanceof Class<?> type) return type.getField(name).get(null);
        String property = Character.toUpperCase(name.charAt(0)) + name.substring(1);
        for (Method method : target.getClass().getMethods()) {
            boolean isGetter = method.getName().equals("get" + property) || method.getName().equals("is" + property);
            if (isGetter && method.getParameterCount() == 0) return accessible(method, target.getClass()).invoke(target);
        }
        return "no property " + name + " on " + target.getClass().getName();
    }

    public static Object make(String type, Object... arguments) throws Exception {
        for (Constructor<?> constructor : Class.forName(type).getConstructors()) {
            Object[] actual = fit(constructor.getParameterTypes(), false, arguments);
            if (actual != null) return constructor.newInstance(actual);
        }
        return "no constructor of " + type;
    }

    /** The same method of a public class or interface, if this one's class is not public. */
    private static Method accessible(Method method, Class<?> type) {
        if (Modifier.isPublic(method.getDeclaringClass().getModifiers())) return method;
        for (Class<?> current = type; current != null; current = current.getSuperclass()) {
            for (Class<?> candidate : List.of(current.getInterfaces())) {
                try {
                    return candidate.getMethod(method.getName(), method.getParameterTypes());
                } catch (NoSuchMethodException e) {
                    // The next one may have it.
                }
            }
        }
        return method;
    }

    private static Object[] fit(Class<?>[] types, boolean isVariable, Object[] arguments) {
        if (isVariable && types[types.length - 1] == Object[].class && arguments.length >= types.length - 1) {
            Object[] actual = new Object[types.length];
            Object[] rest = new Object[arguments.length - types.length + 1];
            System.arraycopy(arguments, 0, actual, 0, types.length - 1);
            System.arraycopy(arguments, types.length - 1, rest, 0, rest.length);
            actual[types.length - 1] = rest;
            return actual;
        }
        if (types.length != arguments.length) return null;
        for (int i = 0; i < types.length; i++) {
            Class<?> type = types[i];
            Object argument = arguments[i];
            boolean fits = type == int.class ? argument instanceof Integer
                : type == long.class ? argument instanceof Long
                : type == double.class ? argument instanceof Double
                : type == boolean.class ? argument instanceof Boolean
                : type == char.class ? argument instanceof Character
                : !type.isPrimitive() && (argument == null || type.isInstance(argument));
            if (!fits) return null;
        }
        return arguments;
    }
}
