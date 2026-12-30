// A checked exception that an InvocationHandler throws from a method that does not
// declare it must arrive wrapped in UndeclaredThrowableException; subclasses of a
// declared one, RuntimeExceptions and Errors pass unchanged.
import java.io.*;
import java.lang.reflect.*;

public class ProxyUndeclaredThrowable {
    interface Ops { void plain(); void io() throws IOException; }
    static class Custom extends Throwable { Custom() { super("custom"); } }

    static void call(String name, Throwable thrown, boolean io) {
        Ops o = (Ops) Proxy.newProxyInstance(Ops.class.getClassLoader(), new Class<?>[]{Ops.class}, (p, m, a) -> { throw thrown; });
        try {
            if (io) o.io(); else o.plain();
        } catch (UndeclaredThrowableException e) {
            System.out.println(name + " = wrapped " + e.getUndeclaredThrowable().getClass().getSimpleName() + " " + (e.getCause() == e.getUndeclaredThrowable()));
        } catch (Throwable t) {
            System.out.println(name + " = " + t.getClass().getSimpleName());
        }
    }

    public static void main(String[] args) {
        call("plain throws IOException", new IOException("x"), false);
        call("plain throws Custom", new Custom(), false);
        call("plain throws IllegalStateException", new IllegalStateException(), false);
        call("plain throws AssertionError", new AssertionError(), false);
        call("io throws FileNotFoundException", new FileNotFoundException("y"), true);
        call("io throws Exception", new Exception("z"), true);
    }
}
