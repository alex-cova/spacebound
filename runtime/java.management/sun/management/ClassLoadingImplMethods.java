package sun.management;

/** A method that replaces the native one of <code>ClassLoadingImpl</code>. See the README of these sources. */
final class ClassLoadingImplMethods {
    static void setVerboseClass(boolean on) {
        if (on) throw new UnsupportedOperationException("A native program loads no classes to tell about");
    }
}
