package java.lang;

/** Reaches the package-private `Class.getClassLoader0` from inside java.lang. */
public class Loader0 {
    public static ClassLoader of(Class<?> c) {
        return c.getClassLoader0();
    }
}
