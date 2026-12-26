package java.lang;

import java.net.URL;
import java.security.ProtectionDomain;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.WeakHashMap;
import java.util.concurrent.ConcurrentHashMap;
import java.util.stream.Stream;

/** The packages of a <code>ClassLoader</code>. See the README of these sources. */
public final class ClassLoaderMethods {
    private static final Map<ClassLoader, ConcurrentHashMap<String, Package>> DEFINED = new WeakHashMap<>();

    /** Those that calls of <code>definePackage</code> made. */
    private static ConcurrentHashMap<String, Package> defined(ClassLoader loader) {
        synchronized (DEFINED) {
            return DEFINED.computeIfAbsent(loader, key -> new ConcurrentHashMap<>());
        }
    }

    static Package getDefinedPackage(ClassLoader loader, String name) {
        Objects.requireNonNull(name, "name cannot be null");
        Package found = Packages.of(Packages.number(loader), name);
        return found != null ? found : defined(loader).get(name);
    }

    static Stream<Package> packages(ClassLoader loader) {
        List<Package> all = new ArrayList<>(Packages.all(Packages.number(loader)));
        all.addAll(defined(loader).values());
        return all.stream();
    }

    static Package[] getDefinedPackages(ClassLoader loader) {
        return packages(loader).toArray(Package[]::new);
    }

    static Package definePackage(
            ClassLoader loader, String name, String specTitle, String specVersion, String specVendor, String implTitle,
            String implVersion, String implVendor, URL sealBase) {
        Objects.requireNonNull(name);
        Package made = new Package(name, specTitle, specVersion, specVendor, implTitle, implVersion, implVendor, sealBase, loader);
        if (Packages.of(Packages.number(loader), name) != null || defined(loader).putIfAbsent(name, made) != null) {
            throw new IllegalArgumentException(name);
        }
        return made;
    }

    /** Comes before any class that a loader makes from bytes. The program only has compiled classes. */
    static ProtectionDomain preDefineClass(ClassLoader loader, String name, ProtectionDomain domain) {
        if (name != null && (name.isEmpty() || name.indexOf('/') != -1 || name.charAt(0) == '[')) {
            throw new NoClassDefFoundError("IllegalName: " + name);
        }
        if (name != null && name.startsWith("java.") && loader != ClassLoader.getPlatformClassLoader()) {
            throw new SecurityException("Prohibited package name: " + name.substring(0, name.lastIndexOf('.')));
        }
        throw new UnsupportedOperationException(
                "Spacebound compiles classes ahead of time and cannot define " + (name == null ? "a class" : name)
                        + " while the program runs");
    }

    /** For the loader of the JVM itself. */
    public static Package bootPackage(String name) {
        return Packages.of(0, name);
    }

    public static Stream<Package> bootPackages() {
        return Packages.all(0).stream();
    }
}
