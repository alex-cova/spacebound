package java.lang.reflect;

import java.lang.ClassMethods;
import java.lang.annotation.Annotation;
import java.util.Set;
import java.util.StringJoiner;
import sun.reflect.annotation.TypeAnnotation.TypeAnnotationTarget;
import sun.reflect.annotation.TypeAnnotationParser;
import sun.reflect.generics.reflectiveObjects.ParameterizedTypeImpl;

/** Methods of <code>Executable</code> that the runtime does not have. See the README of these sources. */
final class ExecutableMethods {
    static Parameter[] getParameters0(Executable executable) {
        return executable.getParameters();
    }

    static String toGenericString(Executable executable) {
        StringBuilder text = new StringBuilder();
        boolean isMethod = executable instanceof Method;
        int modifiers = executable.getModifiers() & (isMethod ? Modifier.methodModifiers() : Modifier.constructorModifiers());
        boolean isDefault = isMethod && ((Method) executable).isDefault();
        if (isDefault) {
            int access = modifiers & (Modifier.PUBLIC | Modifier.PROTECTED | Modifier.PRIVATE);
            append(text, access);
            text.append("default ");
            modifiers &= ~access;
        }
        append(text, modifiers);
        TypeVariable<?>[] variables = executable.getTypeParameters();
        if (variables.length > 0) {
            StringJoiner bounds = new StringJoiner(",", "<", "> ");
            for (TypeVariable<?> variable : variables) {
                bounds.add(ClassMethods.typeVarBounds(variable));
            }
            text.append(bounds);
        }
        if (isMethod) {
            text.append(((Method) executable).getGenericReturnType().getTypeName()).append(' ');
        }
        text.append(executable.getDeclaringClass().getTypeName());
        if (isMethod) {
            text.append('.').append(executable.getName());
        }
        Type[] parameters = executable.getGenericParameterTypes();
        StringJoiner list = new StringJoiner(",", "(", ")");
        for (int i = 0; i < parameters.length; i++) {
            String name = parameters[i].getTypeName();
            boolean isLast = i == parameters.length - 1;
            list.add(isLast && executable.isVarArgs() && name.endsWith("[]") ? name.substring(0, name.length() - 2) + "..." : name);
        }
        text.append(list);
        String before = " throws ";
        for (Type thrown : executable.getGenericExceptionTypes()) {
            text.append(before).append(thrown.getTypeName());
            before = ",";
        }
        return text.toString();
    }

    static Set<AccessFlag> accessFlags(Executable executable) {
        return AccessFlag.maskToAccessFlags(executable.getModifiers(), AccessFlag.Location.METHOD);
    }

    static <T extends Annotation> T[] getAnnotationsByType(Executable executable, Class<T> type) {
        return AccessibleObjectMethods.annotationsByType(executable, type);
    }

    static <T extends Annotation> T[] getDeclaredAnnotationsByType(Executable executable, Class<T> type) {
        return AccessibleObjectMethods.annotationsByType(executable, type);
    }

    static AnnotatedType getAnnotatedReturnType(Executable executable) {
        Type type = executable instanceof Method method ? method.getGenericReturnType() : executable.getDeclaringClass();
        return TypeAnnotationParser.buildAnnotatedType(
                null, null, executable, executable.getDeclaringClass(), type, TypeAnnotationTarget.METHOD_RETURN);
    }

    static AnnotatedType getAnnotatedReceiverType(Executable executable) {
        Class<?> type = executable.getDeclaringClass();
        if (executable instanceof Constructor<?>) {
            // The receiver of the constructor of an inner class is the object around it.
            if (type.getDeclaringClass() == null || Modifier.isStatic(type.getModifiers())) {
                return null;
            }
            type = type.getDeclaringClass();
        } else if (Modifier.isStatic(executable.getModifiers())) {
            return null;
        }
        return TypeAnnotationParser.buildAnnotatedType(
                null, null, executable, executable.getDeclaringClass(), parameterize(type), TypeAnnotationTarget.METHOD_RECEIVER);
    }

    private static Type parameterize(Class<?> type) {
        TypeVariable<?>[] variables = type.getTypeParameters();
        Class<?> outer = type.getDeclaringClass();
        Type owner = outer == null || Modifier.isStatic(type.getModifiers()) ? null : parameterize(outer);
        boolean isPlain = variables.length == 0 && (owner == null || owner instanceof Class<?>);
        return isPlain ? type : ParameterizedTypeImpl.make(type, variables, owner);
    }

    static AnnotatedType[] getAnnotatedParameterTypes(Executable executable) {
        Type[] types = executable.getGenericParameterTypes();
        Class<?>[] all = executable.getParameterTypes();
        return TypeAnnotationParser.buildAnnotatedTypes(
                null, null, executable, executable.getDeclaringClass(), types.length == all.length ? types : all,
                TypeAnnotationTarget.METHOD_FORMAL_PARAMETER);
    }

    static AnnotatedType[] getAnnotatedExceptionTypes(Executable executable) {
        return TypeAnnotationParser.buildAnnotatedTypes(
                null, null, executable, executable.getDeclaringClass(), executable.getGenericExceptionTypes(),
                TypeAnnotationTarget.THROWS);
    }

    private static void append(StringBuilder text, int modifiers) {
        if (modifiers != 0) {
            text.append(Modifier.toString(modifiers)).append(' ');
        }
    }
}
