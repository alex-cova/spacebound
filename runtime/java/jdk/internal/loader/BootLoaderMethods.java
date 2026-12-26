package jdk.internal.loader;

import java.lang.ClassLoaderMethods;
import java.util.concurrent.ConcurrentHashMap;
import java.util.stream.Stream;

/** Methods of <code>BootLoader</code>, for classes of the JDK. See the README of these sources. */
final class BootLoaderMethods {
    private static final ConcurrentHashMap<?, ?> VALUES = new ConcurrentHashMap<>();

    static ConcurrentHashMap<?, ?> getClassLoaderValueMap() {
        return VALUES;
    }

    /** The program has one unnamed module. */
    static Module getUnnamedModule() {
        return ClassLoader.getSystemClassLoader().getUnnamedModule();
    }

    static Package getDefinedPackage(String name) {
        return ClassLoaderMethods.bootPackage(name);
    }

    static Stream<Package> packages() {
        return ClassLoaderMethods.bootPackages();
    }

    static Class<?> loadClassOrNull(String name) {
        try {
            return Class.forName(name, false, null);
        } catch (ClassNotFoundException e) {
            return null;
        }
    }

    static Class<?> loadClass(Module module, String name) {
        Class<?> found = loadClassOrNull(name);
        return found != null && found.getModule() == module ? found : null;
    }
}
