package java.lang;

import java.io.Console;
import java.io.InputStream;
import java.io.PrintStream;
import java.io.IOException;
import java.nio.channels.Channel;
import java.nio.channels.spi.SelectorProvider;
import java.util.Map;
import java.util.Objects;
import java.util.Properties;
import java.util.ResourceBundle;
import jdk.internal.access.SharedSecrets;
import jdk.internal.logger.LazyLoggers;
import jdk.internal.logger.LocalizedLoggerWrapper;
import jdk.internal.reflect.CallerSensitive;
import jdk.internal.reflect.Reflection;

/** Methods of <code>System</code> that the runtime does not have. See the README of these sources. */
final class SystemMethods {
    private static native void setProperties0(Properties properties);

    static Properties getProperties() {
        return System.getProperties();
    }

    static void setProperties(Properties properties) {
        if (properties == null) {
            throw new NullPointerException("null properties");
        }
        System.getProperties();
        setProperties0(properties);
    }

    static Map<String, String> getenv() {
        return System.getenv();
    }

    static void setIn(InputStream input) {
        throw new UnsupportedOperationException("Spacebound cannot redirect System.in");
    }

    static void setOut(PrintStream output) {
        throw new UnsupportedOperationException("Spacebound cannot redirect System.out");
    }

    static void setErr(PrintStream output) {
        throw new UnsupportedOperationException("Spacebound cannot redirect System.err");
    }

    static void setSecurityManager(SecurityManager manager) {
        if (manager != null) {
            throw new UnsupportedOperationException("Spacebound does not support a SecurityManager");
        }
    }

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
