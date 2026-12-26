package java.lang;

import java.util.HashMap;
import java.util.Map;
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

    private static Package make(String name, Class<?> type) {
        Module module = type.getModule();
        String[] versions = module.isNamed() ? null : VERSIONS.get(name);
        return versions == null ? new Package(name, module)
                : new Package(name, versions[0], versions[1], versions[2], versions[3], versions[4], versions[5],
                        null, type.getClassLoader());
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
            String[] values = new String[6];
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
