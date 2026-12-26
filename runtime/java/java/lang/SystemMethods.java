package java.lang;

import java.io.Console;
import java.io.IOException;
import java.nio.channels.Channel;
import java.nio.channels.spi.SelectorProvider;
import java.util.Objects;
import java.util.ResourceBundle;
import jdk.internal.access.SharedSecrets;
import jdk.internal.logger.LazyLoggers;
import jdk.internal.logger.LocalizedLoggerWrapper;
import jdk.internal.reflect.CallerSensitive;
import jdk.internal.reflect.Reflection;

/** Methods of <code>System</code> that the runtime does not have. See the README of these sources. */
final class SystemMethods {
    @CallerSensitive
    static System.Logger getLogger(String name) {
        Objects.requireNonNull(name);
        return LazyLoggers.getLogger(name, Reflection.getCallerClass().getModule());
    }

    @CallerSensitive
    static System.Logger getLogger(String name, ResourceBundle bundle) {
        Objects.requireNonNull(bundle);
        Objects.requireNonNull(name);
        return new LocalizedLoggerWrapper<>(
                LazyLoggers.getLogger(name, Reflection.getCallerClass().getModule()), bundle);
    }

    static Channel inheritedChannel() throws IOException {
        return SelectorProvider.provider().inheritedChannel();
    }

    static Console console() {
        return SharedSecrets.getJavaIOAccess().console();
    }

    static void load(String path) {
        RuntimeMethods.load(null, path);
    }

    static void loadLibrary(String name) {
        RuntimeMethods.loadLibrary(null, name);
    }

    static String mapLibraryName(String name) {
        return "lib" + name + (getName().startsWith("Mac") ? ".dylib" : ".so");
    }

    private static String getName() {
        return System.getProperty("os.name");
    }

    @Deprecated
    static void runFinalization() {}
}
