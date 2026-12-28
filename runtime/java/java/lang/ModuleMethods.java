package java.lang;

import java.io.IOException;
import java.io.InputStream;
import java.lang.annotation.Annotation;
import java.util.Collections;
import java.util.HashSet;
import java.util.IdentityHashMap;
import java.util.Map;
import java.util.Objects;
import java.util.Set;

/** Methods of <code>Module</code> that the runtime does not have. See the README of these sources. */
final class ModuleMethods {
    private static final class Uses {
        static final Map<Module, Set<Class<?>>> BY_MODULE =
                Collections.synchronizedMap(new IdentityHashMap<>());
    }

    private static native Module callerModule();

    private static native void addReads0(Module module, Module other);

    private static native void addExports0(Module module, String pkg, Module other);

    private static native void addOpens0(Module module, String pkg, Module other);

    private static native void addExportsToAll0(Module module, String pkg);

    private static native void addExportsToAllUnnamed0(Module module, String pkg);

    private static native boolean hasPackage(Module module, String pkg);

    private static native String[] packageNames(Module module);

    /** The services that the module descriptor of <code>java.base</code> says it uses. */
    private static final class UsesOfBase {
        static final Set<String> NAMES = Set.of(
                "java.lang.System$LoggerFinder", "java.net.ContentHandlerFactory",
                "java.net.spi.InetAddressResolverProvider", "java.net.spi.URLStreamHandlerProvider",
                "java.nio.channels.spi.AsynchronousChannelProvider", "java.nio.channels.spi.SelectorProvider",
                "java.nio.charset.spi.CharsetProvider", "java.nio.file.spi.FileSystemProvider",
                "java.nio.file.spi.FileTypeDetector", "java.security.Provider", "java.text.spi.BreakIteratorProvider",
                "java.text.spi.CollatorProvider", "java.text.spi.DateFormatProvider",
                "java.text.spi.DateFormatSymbolsProvider", "java.text.spi.DecimalFormatSymbolsProvider",
                "java.text.spi.NumberFormatProvider", "java.time.chrono.AbstractChronology",
                "java.time.chrono.Chronology", "java.time.zone.ZoneRulesProvider", "java.util.random.RandomGenerator",
                "java.util.spi.CalendarDataProvider", "java.util.spi.CalendarNameProvider",
                "java.util.spi.CurrencyNameProvider", "java.util.spi.LocaleNameProvider",
                "java.util.spi.ResourceBundleControlProvider", "java.util.spi.ResourceBundleProvider",
                "java.util.spi.TimeZoneNameProvider", "java.util.spi.ToolProvider", "javax.security.auth.spi.LoginModule",
                "jdk.internal.io.JdkConsoleProvider", "jdk.internal.logger.DefaultLoggerFinder",
                "sun.text.spi.JavaTimeDateTimePatternProvider", "sun.util.locale.provider.LocaleDataMetaInfo",
                "sun.util.resources.LocaleData$CommonResourceBundleProvider",
                "sun.util.resources.LocaleData$SupplementaryResourceBundleProvider", "sun.util.spi.CalendarProvider");
    }

    /** The build finds the providers of a service that a class names, wherever it is. */
    static boolean canUse(Module module, Class<?> service) {
        Objects.requireNonNull(service);
        if (!module.isNamed()) {
            return true;
        }
        Set<Class<?>> found = Uses.BY_MODULE.get(module);
        return found != null && found.contains(service)
                || module.getName().equals("java.base") && UsesOfBase.NAMES.contains(service.getName());
    }

    static Module addUses(Module module, Class<?> service) {
        Objects.requireNonNull(service);
        if (module.isNamed()) {
            checkNativeCaller(module);
            Set<Class<?>> found = Uses.BY_MODULE.get(module);
            if (found == null) {
                found = Collections.synchronizedSet(Collections.newSetFromMap(new IdentityHashMap<>()));
                Uses.BY_MODULE.put(module, found);
            }
            found.add(service);
        }
        return module;
    }

    private static void checkNativeCaller(Module module) {
        Module caller = callerModule();
        if (caller != module) {
            throw new IllegalCallerException(caller + " != " + module);
        }
    }

    static Module addReads(Module module, Module other) {
        Objects.requireNonNull(other);
        if (module.isNamed()) {
            checkNativeCaller(module);
            addReads0(module, other);
        }
        return module;
    }

    static Module addExports(Module module, String pkg, Module other) {
        if (pkg == null) {
            throw new IllegalArgumentException("package is null");
        }
        Objects.requireNonNull(other);
        if (module.isNamed()) {
            checkNativeCaller(module);
            if (!hasPackage(module, pkg)) {
                throw new IllegalArgumentException("package " + pkg + " not in contents");
            }
            addExports0(module, pkg, other);
        }
        return module;
    }

    static Module addOpens(Module module, String pkg, Module other) {
        if (pkg == null) {
            throw new IllegalArgumentException("package is null");
        }
        Objects.requireNonNull(other);
        if (module.isNamed()) {
            // A package that is open to the program is open to all of it.
            Module caller = callerModule();
            if (caller != module && !module.isOpen(pkg, caller)) {
                throw new IllegalCallerException(pkg + " is not open to " + caller);
            }
            if (!hasPackage(module, pkg)) {
                throw new IllegalArgumentException("package " + pkg + " not in contents");
            }
            addOpens0(module, pkg, other);
        }
        return module;
    }

    static boolean isNativeAccessEnabled(Module module) {
        return module.isNamed() && "java.base".equals(module.getName());
    }

    @SuppressWarnings("unchecked")
    static <T extends Annotation> T getAnnotation(Module module, Class<T> type) {
        Objects.requireNonNull(type);
        return null;
    }

    static Annotation[] getAnnotations(Module module) {
        return new Annotation[0];
    }

    static Annotation[] getDeclaredAnnotations(Module module) {
        return new Annotation[0];
    }

    static Set<String> getPackages(Module module) {
        String[] names = packageNames(module);
        Set<String> packages = new HashSet<>();
        for (String name : names) {
            packages.add(name);
        }
        return Collections.unmodifiableSet(packages);
    }

    static ModuleLayer getLayer(Module module) {
        return module.isNamed() ? ModuleLayer.boot() : null;
    }

    static InputStream getResourceAsStream(Module module, String name) throws IOException {
        String path = name.startsWith("/") ? name.substring(1) : name;
        ClassLoader loader = module.getClassLoader();
        return loader == null ? Object.class.getResourceAsStream("/" + path) : loader.getResourceAsStream(path);
    }
}
