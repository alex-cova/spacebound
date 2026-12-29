package java.lang;

import java.net.MalformedURLException;
import java.net.URI;
import java.net.URL;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;

/** The packages that a program asked for: one object for each name, as with the loaders of the JVM. */
final class Packages {
    private static final ConcurrentHashMap<String, Package> FOUND = new ConcurrentHashMap<>();
    private static final Map<String, String[]> VERSIONS = versions();

    static Package of(Class<?> type) {
        String name = type.getPackageName();
        Package found = FOUND.get(name);
        if (found == null) {
            Package made = make(name, type);
            found = FOUND.putIfAbsent(name, made);
            found = found == null ? made : found;
        }
        return found;
    }

    /** The number of a loader of the JVM: its own, the platform's and the program's. */
    static int number(ClassLoader loader) {
        return loader == null ? 0 : loader == ClassLoader.getPlatformClassLoader() ? 1
                : loader == ClassLoader.getSystemClassLoader() ? 2 : -1;
    }

    /** The package with this name that has classes of the loader, or null. */
    static Package of(int loader, String name) {
        Class<?> member = member(loader, name);
        return member == null ? null : of(member);
    }

    /** All packages with classes of the loader. */
    static List<Package> all(int loader) {
        Set<String> names = new HashSet<>();
        List<Package> all = new ArrayList<>();
        for (String line : names(loader).split("\n")) {
            if (!line.isEmpty() && names.add(line)) {
                all.add(of(loader, line.substring(1)));
            }
        }
        return all;
    }

    /** Any class of the program in this package. */
    private static native Class<?> member(int loader, String name);

    /** An equals sign and the package of each class of the loader, on lines of their own. */
    private static native String names(int loader);

    private static Package make(String name, Class<?> type) {
        Module module = type.getModule();
        String[] versions = module.isNamed() ? null : VERSIONS.get(name);
        return versions == null ? new Package(name, module)
                : new Package(name, versions[0], versions[1], versions[2], versions[3], versions[4], versions[5],
                        "true".equalsIgnoreCase(versions[6]) ? sealBase() : null, type.getClassLoader());
    }

    /** The JVM has the URL of the jar here. The program stands for all of its inputs. */
    private static URL sealBase() {
        try {
            return URI.create("file:/spacebound-image/").toURL();
        } catch (MalformedURLException e) {
            throw new AssertionError(e);
        }
    }

    /**
     * What the manifests of the inputs say about their packages: a line with the name, and one for each value,
     * which starts with an equals sign if there is one.
     */
    private static native String text();

    private static Map<String, String[]> versions() {
        Map<String, String[]> packages = new HashMap<>();
        String text = text();
        int at = 0;
        while (at < text.length()) {
            String name = null;
            String[] values = new String[7];
            for (int i = -1; i < values.length; i++) {
                int end = text.indexOf('\n', at);
                String line = text.substring(at, end);
                if (i < 0) {
                    name = line;
                } else if (!line.isEmpty()) {
                    values[i] = line.substring(1);
                }
                at = end + 1;
            }
            packages.put(name, values);
        }
        return packages;
    }
}
