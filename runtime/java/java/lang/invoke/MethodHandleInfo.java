package java.lang.invoke;

import java.lang.reflect.Member;
import java.util.Objects;

/** The JDK's class asks <code>MethodHandleNatives</code>, a part of its JVM, for the names. */
public interface MethodHandleInfo {
    int REF_getField = 1;
    int REF_getStatic = 2;
    int REF_putField = 3;
    int REF_putStatic = 4;
    int REF_invokeVirtual = 5;
    int REF_invokeStatic = 6;
    int REF_invokeSpecial = 7;
    int REF_newInvokeSpecial = 8;
    int REF_invokeInterface = 9;

    int getReferenceKind();

    Class<?> getDeclaringClass();

    String getName();

    MethodType getMethodType();

    <T extends Member> T reflectAs(Class<T> expected, MethodHandles.Lookup lookup);

    int getModifiers();

    default boolean isVarArgs() {
        return getReferenceKind() > REF_putStatic && (getModifiers() & 0x0080) != 0;
    }

    static String referenceKindToString(int referenceKind) {
        return switch (referenceKind) {
            case REF_getField -> "getField";
            case REF_getStatic -> "getStatic";
            case REF_putField -> "putField";
            case REF_putStatic -> "putStatic";
            case REF_invokeVirtual -> "invokeVirtual";
            case REF_invokeStatic -> "invokeStatic";
            case REF_invokeSpecial -> "invokeSpecial";
            case REF_newInvokeSpecial -> "newInvokeSpecial";
            case REF_invokeInterface -> "invokeInterface";
            default -> throw new IllegalArgumentException("invalid reference kind: " + referenceKind);
        };
    }

    static String toString(int kind, Class<?> defc, String name, MethodType type) {
        Objects.requireNonNull(name);
        Objects.requireNonNull(type);
        return referenceKindToString(kind) + " " + defc.getName() + "." + name + ":" + type;
    }
}
