package jdk.internal.access;

import java.io.InputStream;
import java.lang.annotation.Annotation;
import java.lang.reflect.AccessibleObjectMethods;
import java.nio.charset.StandardCharsets;
import java.util.Map;
import java.util.WeakHashMap;
import java.util.concurrent.ConcurrentHashMap;
import jdk.internal.vm.ThreadContainer;

/** Methods of <code>JavaLangAccess</code>, whose object is null. See the README of these sources. */
final class JavaLangAccessMethods {
    /** Apart, so that a program without class loaders does not get a map. */
    private static final class Loaders {
        static final Map<ClassLoader, ConcurrentHashMap<?, ?>> VALUES = new WeakHashMap<>();
    }

    static ConcurrentHashMap<?, ?> createOrGetClassLoaderValueMap(JavaLangAccess access, ClassLoader loader) {
        synchronized (Loaders.VALUES) {
            return Loaders.VALUES.computeIfAbsent(loader, key -> new ConcurrentHashMap<>());
        }
    }

    static Map<Class<? extends Annotation>, Annotation> getDeclaredAnnotationMap(JavaLangAccess access, Class<?> type) {
        return AccessibleObjectMethods.declaredAnnotations(type);
    }

    static byte[] getBytesUTF8NoRepl(JavaLangAccess access, String text) {
        for (int i = 0; i < text.length(); i++) {
            char unit = text.charAt(i);
            if (Character.isHighSurrogate(unit) && i + 1 < text.length() && Character.isLowSurrogate(text.charAt(i + 1))) {
                i++;
            } else if (Character.isSurrogate(unit)) {
                throw new IllegalArgumentException("unmappable");
            }
        }
        return text.getBytes(StandardCharsets.UTF_8);
    }

    static String newStringUTF8NoRepl(JavaLangAccess access, byte[] bytes, int from, int count) {
        String text = new String(bytes, from, count, StandardCharsets.UTF_8);
        if (text.indexOf('\uFFFD') != -1 && !isValid(bytes, from, count)) {
            throw new IllegalArgumentException("malformed input");
        }
        return text;
    }

    /** Whether the text comes back as the same bytes. A replaced one does not. */
    private static boolean isValid(byte[] bytes, int from, int count) {
        byte[] again = new String(bytes, from, count, StandardCharsets.UTF_8).getBytes(StandardCharsets.UTF_8);
        return java.util.Arrays.equals(bytes, from, from + count, again, 0, again.length);
    }

    static int countPositives(JavaLangAccess access, byte[] bytes, int from, int count) {
        int i = 0;
        while (i < count && bytes[from + i] >= 0) {
            i++;
        }
        return i;
    }

    static char getUTF16Char(JavaLangAccess access, byte[] bytes, int index) {
        return (char) ((bytes[2 * index] & 0xff) | (bytes[2 * index + 1] & 0xff) << 8);
    }

    static String join(JavaLangAccess access, String prefix, String suffix, String delimiter, String[] parts, int count) {
        StringBuilder text = new StringBuilder(prefix);
        for (int i = 0; i < count; i++) {
            if (i > 0) {
                text.append(delimiter);
            }
            text.append(parts[i]);
        }
        return text.append(suffix).toString();
    }

    static void setCause(JavaLangAccess access, Throwable error, Throwable cause) {
        error.initCause(cause);
    }

    static void registerShutdownHook(JavaLangAccess access, int number, boolean evenLate, Runnable task) {
        RuntimeMethods.registerShutdownHook(number, evenLate, task);
    }

    static InputStream initialSystemIn(JavaLangAccess access) {
        return System.in;
    }

    static Thread[] getAllThreads(JavaLangAccess access) {
        return ThreadMethods.getAllThreads();
    }

    static void exit(JavaLangAccess access, int status) {
        System.exit(status);
    }

    static void start(JavaLangAccess access, Thread thread, ThreadContainer container) {
        ContainedThreads.start(thread, container);
    }

    /** Type annotations are not kept in the image; callers see an untagged type. */
    static byte[] getRawClassAnnotations(JavaLangAccess access, Class<?> type) {
        return null;
    }

    static byte[] getRawClassTypeAnnotations(JavaLangAccess access, Class<?> type) {
        return null;
    }

    static byte[] getRawExecutableTypeAnnotations(JavaLangAccess access, java.lang.reflect.Executable executable) {
        return null;
    }

    static jdk.internal.reflect.ConstantPool getConstantPool(JavaLangAccess access, Class<?> type) {
        return null;
    }
}
