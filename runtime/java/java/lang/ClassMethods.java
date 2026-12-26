package java.lang;

import java.lang.constant.ClassDesc;
import java.lang.reflect.Modifier;
import java.lang.reflect.Type;
import java.lang.reflect.TypeVariable;
import java.security.ProtectionDomain;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Objects;
import java.util.Optional;

/** Methods of <code>Class</code> that the runtime does not have. See the README of these sources. */
public final class ClassMethods {
    static Class<?> forName(Module module, String name) {
        Objects.requireNonNull(module);
        Objects.requireNonNull(name);
        try {
            Class<?> found = Class.forName(name, false, module.getClassLoader());
            return found.getModule() == module ? found : null;
        } catch (ClassNotFoundException e) {
            return null;
        }
    }

    static Optional<ClassDesc> describeConstable(Class<?> type) {
        return Optional.of(ClassDesc.ofDescriptor(type.descriptorString()));
    }

    static Package getPackage(Class<?> type) {
        return type.isArray() || type.isPrimitive() ? null : Packages.of(type);
    }

    static ProtectionDomain getProtectionDomain(Class<?> type) {
        return type.getModule().isNamed() || type.isPrimitive() || type.isArray()
                ? ProgramDomains.OfJDK.DOMAIN : ProgramDomains.OfProgram.DOMAIN;
    }

    static String toGenericString(Class<?> type) {
        if (type.isPrimitive()) {
            return type.toString();
        }
        StringBuilder text = new StringBuilder();
        Class<?> component = type;
        int depth = 0;
        for (; component.isArray(); depth++) {
            component = component.getComponentType();
        }
        if (depth > 0) {
            text.append(component.getName());
        } else {
            int modifiers = type.getModifiers() & Modifier.classModifiers();
            if (modifiers != 0) {
                text.append(Modifier.toString(modifiers)).append(' ');
            }
            if (type.isAnnotation()) {
                text.append('@');
            }
            text.append(type.isInterface() ? "interface" : type.isEnum() ? "enum" : type.isRecord() ? "record" : "class");
            text.append(' ').append(type.getName());
        }
        String before = "<";
        for (TypeVariable<?> variable : component.getTypeParameters()) {
            text.append(before).append(typeVarBounds(variable));
            before = ",";
        }
        return text.append(before.equals(",") ? ">" : "").append("[]".repeat(depth)).toString();
    }

    /** A type variable as it is declared. */
    public static String typeVarBounds(TypeVariable<?> variable) {
        Type[] bounds = variable.getBounds();
        if (bounds.length == 1 && bounds[0].equals(Object.class)) {
            return variable.getName();
        }
        StringBuilder text = new StringBuilder(variable.getName());
        String before = " extends ";
        for (Type bound : bounds) {
            text.append(before).append(bound.getTypeName());
            before = " & ";
        }
        return text.toString();
    }

    /** Names with a semicolon after each, or null for a class that is not sealed. */
    private static native String permittedNames(Class<?> type);

    static boolean isSealed(Class<?> type) {
        return !type.isArray() && !type.isPrimitive() && permittedNames(type) != null;
    }

    static Class<?>[] getPermittedSubclasses(Class<?> type) {
        String names = type.isArray() || type.isPrimitive() ? null : permittedNames(type);
        if (names == null) {
            return null;
        }
        List<Class<?>> permitted = new ArrayList<>();
        for (String name : names.split(";")) {
            try {
                Class<?> found = Class.forName(name.replace('/', '.'), false, type.getClassLoader());
                if (found.getSuperclass() == type || Arrays.asList(found.getInterfaces()).contains(type)) {
                    permitted.add(found);
                }
            } catch (ClassNotFoundException e) {
                // The JVM leaves it out too.
            }
        }
        return permitted.toArray(new Class<?>[0]);
    }

    static boolean isHidden(Class<?> type) {
        return false;
    }

    /** Classes in a native program have no signatures. */
    static Object[] getSigners(Class<?> type) {
        return null;
    }
}
