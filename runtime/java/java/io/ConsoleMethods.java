package java.io;

import jdk.internal.io.JdkConsoleImpl;

/** A method that replaces the one of <code>Console</code>. See the README of these sources. */
final class ConsoleMethods {
    /** The JDK's method first looks for a console in a module, for the property <code>jdk.console</code>. */
    static Console instantiateConsole(boolean isTerminal) {
        return isTerminal ? new ProxyingConsole(new JdkConsoleImpl(Console.CHARSET)) : null;
    }

    /** The same for the JDKs whose method looks for the terminal itself, as 21.0.11 does. */
    static Console instantiateConsole() {
        // Standard input and standard output.
        return instantiateConsole((ttyStatus() & 3) == 3);
    }

    private static native int ttyStatus();
}
