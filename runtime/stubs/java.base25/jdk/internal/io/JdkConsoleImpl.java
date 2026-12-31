package jdk.internal.io;

import java.nio.charset.Charset;

/** JDK 25's two-charset class, for the compiler only. See scripts/build-runtime-classes.sh. */
public final class JdkConsoleImpl implements JdkConsole {
    public JdkConsoleImpl(Charset in, Charset out) {}

    @Override
    public java.io.PrintWriter writer() {
        return null;
    }

    @Override
    public java.io.Reader reader() {
        return null;
    }

    @Override
    public JdkConsole format(String format, Object... args) {
        return null;
    }

    @Override
    public JdkConsole printf(String format, Object... args) {
        return null;
    }

    @Override
    public String readLine(String fmt, Object... args) {
        return null;
    }

    @Override
    public String readLine() {
        return null;
    }

    @Override
    public char[] readPassword(String fmt, Object... args) {
        return null;
    }

    @Override
    public char[] readPassword() {
        return null;
    }

    @Override
    public void flush() {}

    @Override
    public Charset charset() {
        return null;
    }
}
