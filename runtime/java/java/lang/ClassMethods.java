package java.lang;

import java.lang.annotation.Annotation;
import java.lang.constant.ClassDesc;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.lang.reflect.RecordComponent;
import java.lang.reflect.AccessFlag;
import java.lang.reflect.AccessibleObjectMethods;
import java.lang.reflect.AnnotatedType;
import java.lang.reflect.Modifier;
import java.lang.reflect.Type;
import java.lang.reflect.TypeVariable;
import java.security.ProtectionDomain;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Objects;
import java.util.Optional;
import java.util.Set;
import sun.reflect.annotation.AnnotationSupport;
import sun.reflect.annotation.TypeAnnotationParser;

/** Methods of <code>Class</code> that the runtime does not have. See the README of these sources. */
public final class ClassMethods {
    static Class<?> forName(Module module, String name) {
        Objects.requireNonNull(module);
        Objects.requireNonNull(name);
        if (name.startsWith("[")) {
            return null;
        }
        try {
            Class<?> found = Class.forName(name, false, module.getClassLoader());
            return found.getModule() == module ? found : null;
        } catch (ClassNotFoundException e) {
            return null;
        }
    }

    static Class<?> forName0(String name, boolean initialize, ClassLoader loader, Class<?> caller)
            throws ClassNotFoundException {
        return Class.forName(name, initialize, loader);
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

    static ProtectionDomain getProtectionDomain0(Class<?> type) {
        return getProtectionDomain(type);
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

    static Class<?>[] getPermittedSubclasses0(Class<?> type) {
        return getPermittedSubclasses(type);
    }

    /** Names with a semicolon after each, or null for a class that is not the host of a nest. */
    private static native String nestNames(Class<?> host);

    static Class<?>[] getNestMembers(Class<?> type) {
        Class<?> host = type.isArray() || type.isPrimitive() ? type : type.getNestHost();
        String names = host.isArray() || host.isPrimitive() ? null : nestNames(host);
        List<Class<?>> members = new ArrayList<>();
        members.add(host);
        for (String name : names == null ? new String[0] : names.split(";")) {
            try {
                members.add(Class.forName(name.replace('/', '.'), false, host.getClassLoader()));
            } catch (ClassNotFoundException e) {
                // The JVM leaves it out too.
            }
        }
        return members.toArray(new Class<?>[0]);
    }

    static Class<?>[] getClasses(Class<?> type) {
        List<Class<?>> classes = new ArrayList<>();
        for (Class<?> each = type; each != null; each = each.getSuperclass()) {
            for (Class<?> member : each.getDeclaredClasses()) {
                if (Modifier.isPublic(member.getModifiers())) {
                    classes.add(member);
                }
            }
        }
        return classes.toArray(new Class<?>[0]);
    }

    static Set<AccessFlag> accessFlags(Class<?> type) {
        int flags = type.getModifiers();
        if (type.isMemberClass() || type.isLocalClass() || type.isAnonymousClass() || type.isArray()) {
            return AccessFlag.maskToAccessFlags(flags, AccessFlag.Location.INNER_CLASS);
        }
        // Compilers set this one for every class, and getModifiers leaves it out.
        boolean isSuper = !type.isInterface() && !type.isPrimitive();
        return AccessFlag.maskToAccessFlags(isSuper ? flags | AccessFlag.SUPER.mask() : flags, AccessFlag.Location.CLASS);
    }

    static AnnotatedType getAnnotatedSuperclass(Class<?> type) {
        return type == Object.class || type.isInterface() || type.isArray() || type.isPrimitive() ? null
                : TypeAnnotationParser.buildAnnotatedSuperclass(null, null, type);
    }

    static AnnotatedType[] getAnnotatedInterfaces(Class<?> type) {
        return TypeAnnotationParser.buildAnnotatedInterfaces(null, null, type);
    }

    static <A extends Annotation> A[] getAnnotationsByType(Class<?> type, Class<A> annotation) {
        Objects.requireNonNull(annotation);
        return AnnotationSupport.getAssociatedAnnotations(
                AccessibleObjectMethods.declaredAnnotations(type), type, annotation);
    }

    static <A extends Annotation> A[] getDeclaredAnnotationsByType(Class<?> type, Class<A> annotation) {
        Objects.requireNonNull(annotation);
        return AnnotationSupport.getDirectlyAndIndirectlyPresent(
                AccessibleObjectMethods.declaredAnnotations(type), annotation);
    }

    static boolean isHidden(Class<?> type) {
        return hasHiddenName(type);
    }

    static boolean isUnnamedClass(Class<?> type) {
        return !type.getModule().isNamed();
    }

    private static native boolean hasHiddenName(Class<?> type);

    /** Classes in a native program have no signatures. */
    static Object[] getSigners(Class<?> type) {
        return null;
    }

    static Class<?>[] getInterfaces0(Class<?> type) {
        return type.getInterfaces();
    }

    static Class<?> getDeclaringClass0(Class<?> type) {
        return type.getDeclaringClass();
    }

    static String getSimpleBinaryName0(Class<?> type) {
        if (type.isArray() || type.isPrimitive() || type.getEnclosingClass() == null) {
            return null;
        }
        return type.getSimpleName();
    }

    static String getGenericSignature0(Class<?> type) {
        return genericSignature(type);
    }

    private static native String genericSignature(Class<?> type);

    static int getClassAccessFlagsRaw0(Class<?> type) {
        return rawAccessFlags(type);
    }

    private static native int rawAccessFlags(Class<?> type);

    static int getClassFileVersion0(Class<?> type) {
        return 65;
    }

    static Field[] getDeclaredFields0(Class<?> type, boolean publicOnly) {
        Field[] all = type.getDeclaredFields();
        if (!publicOnly) {
            return all;
        }
        List<Field> out = new ArrayList<>();
        for (Field field : all) {
            if (Modifier.isPublic(field.getModifiers())) {
                out.add(field);
            }
        }
        return out.toArray(new Field[0]);
    }

    static Method[] getDeclaredMethods0(Class<?> type, boolean publicOnly) {
        Method[] all = type.getDeclaredMethods();
        if (!publicOnly) {
            return all;
        }
        List<Method> out = new ArrayList<>();
        for (Method method : all) {
            if (Modifier.isPublic(method.getModifiers())) {
                out.add(method);
            }
        }
        return out.toArray(new Method[0]);
    }

    static Constructor<?>[] getDeclaredConstructors0(Class<?> type, boolean publicOnly) {
        Constructor<?>[] all = type.getDeclaredConstructors();
        if (!publicOnly) {
            return all;
        }
        List<Constructor<?>> out = new ArrayList<>();
        for (Constructor<?> constructor : all) {
            if (Modifier.isPublic(constructor.getModifiers())) {
                out.add(constructor);
            }
        }
        return out.toArray(new Constructor<?>[0]);
    }

    static Class<?>[] getDeclaredClasses0(Class<?> type) {
        return type.getDeclaredClasses();
    }

    static byte[] getRawAnnotations(Class<?> type) {
        return null;
    }

    static byte[] getRawTypeAnnotations(Class<?> type) {
        return null;
    }

    static jdk.internal.reflect.ConstantPool getConstantPool(Class<?> type) {
        return null;
    }

    /**
     * The enclosing method (or constructor) information as the JVM returns it:
     * the declaring class, the name, and the descriptor, or null when the
     * class is not local or anonymous.
     */
    static Object[] getEnclosingMethod0(Class<?> type) {
        Method method = type.getEnclosingMethod();
        if (method != null) {
            return new Object[] {
                method.getDeclaringClass(),
                method.getName(),
                descriptor(method.getReturnType(), method.getParameterTypes())
            };
        }
        Constructor<?> constructor = type.getEnclosingConstructor();
        if (constructor != null) {
            return new Object[] {
                constructor.getDeclaringClass(),
                "<init>",
                descriptor(void.class, constructor.getParameterTypes())
            };
        }
        return null;
    }

    private static String descriptor(Class<?> result, Class<?>... parameters) {
        StringBuilder text = new StringBuilder("(");
        for (Class<?> parameter : parameters) {
            appendDescriptor(text, parameter);
        }
        return text.append(')').toString().concat(singleDescriptor(result));
    }

    private static String singleDescriptor(Class<?> type) {
        StringBuilder text = new StringBuilder();
        appendDescriptor(text, type);
        return text.toString();
    }

    private static void appendDescriptor(StringBuilder text, Class<?> type) {
        if (type == void.class) {
            text.append('V');
        } else if (type == boolean.class) {
            text.append('Z');
        } else if (type == byte.class) {
            text.append('B');
        } else if (type == char.class) {
            text.append('C');
        } else if (type == short.class) {
            text.append('S');
        } else if (type == int.class) {
            text.append('I');
        } else if (type == long.class) {
            text.append('J');
        } else if (type == float.class) {
            text.append('F');
        } else if (type == double.class) {
            text.append('D');
        } else if (type.isArray()) {
            text.append(type.getName().replace('.', '/'));
        } else {
            text.append('L').append(type.getName().replace('.', '/')).append(';');
        }
    }

    static Class<?> getNestHost0(Class<?> type) {
        return type.getNestHost();
    }

    static Class<?>[] getNestMembers0(Class<?> type) {
        return type.getNestMembers();
    }

    static RecordComponent[] getRecordComponents0(Class<?> type) {
        return type.getRecordComponents();
    }

    static boolean isRecord0(Class<?> type) {
        return type.isRecord();
    }

    static boolean desiredAssertionStatus0(Class<?> type) {
        return false;
    }

}
