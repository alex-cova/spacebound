package java.lang;

import java.io.File;

/** Methods of <code>Runtime</code> that the runtime does not have. See the README of these sources. */
final class RuntimeMethods {
    private static Runtime.Version version;

    static Runtime.Version version() {
        Runtime.Version known = version;
        if (known == null) {
            StringBuilder text = new StringBuilder();
            for (int number : VersionProps.versionNumbers()) {
                text.append(text.isEmpty() ? "" : ".").append(number);
            }
            VersionProps.pre().ifPresent(pre -> text.append('-').append(pre));
            VersionProps.build().ifPresent(build -> text.append('+').append(build));
            VersionProps.optional().ifPresent(more -> text.append(VersionProps.build().isPresent() ? "-" : "+-").append(more));
            version = known = Runtime.Version.parse(text.toString());
        }
        return known;
    }

    static void load(Runtime runtime, String path) {
        if (!new File(path).isAbsolute()) {
            throw new UnsatisfiedLinkError("Expecting an absolute path of the library: " + path);
        }
        throw new UnsatisfiedLinkError("Can't load library: " + path + " (a native image loads no libraries)");
    }

    static void loadLibrary(Runtime runtime, String name) {
        if (name.indexOf(File.separatorChar) != -1) {
            throw new UnsatisfiedLinkError("Directory separator should not appear in library name: " + name);
        }
        throw new UnsatisfiedLinkError("no " + name + " in java.library.path: "
                + System.getProperty("java.library.path") + " (a native image loads no libraries)");
    }

    @Deprecated
    static void runFinalization(Runtime runtime) {}
}
