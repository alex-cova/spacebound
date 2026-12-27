package java.lang.reflect;

import java.lang.ClassMethods;
import java.lang.annotation.Annotation;
import java.lang.reflect.AccessFlag;
import java.util.Set;
import java.util.StringJoiner;

/** Methods of <code>Executable</code> that the runtime does not have. See the README of these sources. */
final class ExecutableMethods {
    static Parameter[] getParameters0(Executable executable) {
        return executable.getParameters();
    }

    static Set<AccessFlag> accessFlags(Executable executable) {
        return AccessFlag.maskToAccessFlags(executable.getModifiers(), AccessFlag.Location.METHOD);
    }

    static AnnotatedType getAnnotatedReceiverType(Executable executable) {
        return null;
    }

    static <T extends Annotation> T[] getAnnotationsByType(Executable executable, Class<T> type) {
        return ReflectionAnnotations.byType(executable.getAnnotations(), type);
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

    private static void append(StringBuilder text, int modifiers) {
        if (modifiers != 0) {
            text.append(Modifier.toString(modifiers)).append(' ');
        }
    }
}
