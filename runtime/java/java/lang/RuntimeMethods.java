package java.lang;

import java.io.File;
import java.io.IOException;
import java.util.Objects;
import java.util.Set;
import java.util.StringTokenizer;
import jdk.internal.misc.Signal;

/** Methods of <code>Runtime</code> that the runtime does not have. See the README of these sources. */
public final class RuntimeMethods {
    /** The libraries of the JDK whose native methods the runtime has. */
    private static final Set<String> OF_JDK = Set.of("java", "management", "management_ext", "net", "nio", "zip");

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

    /** Has the signals that end a process end the program, after its hooks. */
    private static final class Terminator {
        static {
            for (String name : new String[] {"HUP", "INT", "TERM"}) {
                Signal.handle(new Signal(name), signal -> System.exit(signal.getNumber() + 128));
            }
        }

        static void start() {}
    }

    private static native void addHook(Thread hook);

    static void addShutdownHook(Runtime runtime, Thread hook) {
        addHook(hook);
        Terminator.start();
    }

    private static native void addSystemHook(int number, boolean evenLate, Runnable task);

    /** What a class of the JDK does at the end, after the threads. */
    public static void registerShutdownHook(int number, boolean evenLate, Runnable task) {
        addSystemHook(number, evenLate, Objects.requireNonNull(task));
        Terminator.start();
    }

    private static native long heapSize();

    private static native long heapUsed();

    private static native long maxHeap();

    static long totalMemory(Runtime runtime) {
        return heapSize();
    }

    static long freeMemory(Runtime runtime) {
        return heapSize() - heapUsed();
    }

    /** SPACEBOUND_MAX_HEAP when set; otherwise unlimited. */
    static long maxMemory(Runtime runtime) {
        return maxHeap();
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
        if (OF_JDK.contains(name)) {
            return;
        }
        throw new UnsatisfiedLinkError("no " + name + " in java.library.path: "
                + System.getProperty("java.library.path") + " (a native image loads no libraries)");
    }

    static void gc(Runtime runtime) {
        System.gc();
    }

    @Deprecated
    static Process exec(Runtime runtime, String command) throws IOException {
        return exec(runtime, command, null, null);
    }

    @Deprecated
    static Process exec(Runtime runtime, String command, String[] environment) throws IOException {
        return exec(runtime, command, environment, null);
    }

    @Deprecated
    static Process exec(Runtime runtime, String command, String[] environment, File directory) throws IOException {
        if (command.isEmpty()) {
            throw new IllegalArgumentException("Empty command");
        }
        StringTokenizer parts = new StringTokenizer(command);
        String[] array = new String[parts.countTokens()];
        for (int i = 0; parts.hasMoreTokens(); i++) {
            array[i] = parts.nextToken();
        }
        return exec(runtime, array, environment, directory);
    }

    static Process exec(Runtime runtime, String[] command) throws IOException {
        return exec(runtime, command, null, null);
    }

    static Process exec(Runtime runtime, String[] command, String[] environment) throws IOException {
        return exec(runtime, command, environment, null);
    }

    static Process exec(Runtime runtime, String[] command, String[] environment, File directory) throws IOException {
        return new ProcessBuilder(command).environment(environment).directory(directory).start();
    }

    @Deprecated
    static void runFinalization(Runtime runtime) {}
}
