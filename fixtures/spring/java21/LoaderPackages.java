import java.util.Arrays;
import java.util.stream.Stream;

/** The packages that class loaders know. */
public class LoaderPackages {
    static class Own extends ClassLoader {
        Own(ClassLoader parent) {
            super("own", parent);
        }

        Package define(String name) {
            return definePackage(name, "spec", "1", null, "impl", "2.0", "someone", null);
        }

        Package any(String name) {
            return getPackage(name);
        }

        Package[] all() {
            return getPackages();
        }
    }

    static boolean has(Package[] all, String name) {
        return Arrays.stream(all).anyMatch(each -> each.getName().equals(name));
    }

    public static void main(String[] args) throws Exception {
        ClassLoader app = LoaderPackages.class.getClassLoader();
        System.out.println(app.getDefinedPackage("") == LoaderPackages.class.getPackage());
        System.out.println(app.getDefinedPackage("no.such.name") + " " + app.getDefinedPackage("java.util"));
        System.out.println(has(app.getDefinedPackages(), "") + " " + has(app.getDefinedPackages(), "java.lang"));
        System.out.println(app.getClass().getInterfaces().length + " " + app.getClass().getName());
        boolean clears = false;
        for (Class<?> type = app.getClass(); type != null; type = type.getSuperclass()) {
            clears |= Arrays.stream(type.getDeclaredMethods()).anyMatch(each -> each.getName().equals("clearCache"));
        }
        System.out.println(clears);
        Own own = new Own(app);
        Package made = own.define("a.b");
        System.out.println(made + " " + made.getImplementationVersion() + " " + made.getSpecificationVendor());
        System.out.println(own.getDefinedPackage("a.b") == made);
        System.out.println(own.getDefinedPackages().length + " " + app.getDefinedPackage("a.b"));
        System.out.println(own.any("java.util") + " " + own.any("") + "| " + own.any("a.b") + " " + own.any("a.c"));
        System.out.println(has(own.all(), "a.b") + " " + has(own.all(), "java.lang") + " " + has(Package.getPackages(), "a.b"));
        try {
            own.define("a.b");
        } catch (IllegalArgumentException e) {
            System.out.println(e.getMessage());
        }
        try {
            own.getDefinedPackage(null);
        } catch (NullPointerException e) {
            System.out.println(e.getMessage());
        }
        try (Stream<java.net.URL> none = own.resources("no/such/file")) {
            System.out.println(none.count());
        }
    }
}
