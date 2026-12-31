package java.io;

import java.nio.charset.Charset;
import java.nio.charset.StandardCharsets;
import jdk.internal.io.JdkConsoleImpl;

/**
 * A method that replaces the one of <code>Console</code> for JDK 25 and newer.
 * Those have separate charsets for standard input and standard output. See the
 * README of these sources.
 */
final class ConsoleMethods {
    /** The JDK's method first looks for a console in a module, for the property <code>jdk.console</code>. */
    static Console instantiateConsole() {
        // Standard input and standard output.
        if ((ttyStatus() & 3) != 3) {
            return null;
        }
        return new ProxyingConsole(new JdkConsoleImpl(
                charset("stdin.encoding"), charset("stdout.encoding")));
    }

    private static Charset charset(String property) {
        String name = System.getProperty(property);
        return name == null ? StandardCharsets.UTF_8 : Charset.forName(name);
    }

    private static native int ttyStatus();
}
