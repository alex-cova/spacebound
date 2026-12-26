import java.io.IOException;
import java.io.InputStream;
import java.net.URL;
import java.util.Enumeration;

/** Class loaders, their parents, and what they find. */
public class ClassLoading {
    /** Looks in its parent first, like any loader. */
    static class Plain extends ClassLoader {
        Plain(ClassLoader parent) {
            super(parent);
        }

        Plain(String name, ClassLoader parent) {
            super(name, parent);
        }
    }

    /** Answers for names of its own. */
    static class Renaming extends ClassLoader {
        static {
            System.out.println("parallel " + registerAsParallelCapable());
        }

        Renaming(ClassLoader parent) {
            super(parent);
        }

        @Override
        protected Class<?> loadClass(String name, boolean resolve) throws ClassNotFoundException {
            System.out.println("asked for " + name);
            return super.loadClass(name.replace("Alias", "Used"), resolve);
        }

        @Override
        protected Class<?> findClass(String name) throws ClassNotFoundException {
            System.out.println("find " + name);
            if (name.equals("own")) {
                return Used.class;
            }
            return super.findClass(name);
        }
    }

    static class Used {
        static {
            System.out.println("Used initialized");
        }

        static int count = 3;
    }

    static class Base {
        static {
            System.out.println("Base initialized");
        }
    }

    static class Derived extends Base {
        static int count = 1;

        static {
            System.out.println("Derived initialized");
        }
    }

    static class Broken {
        static int count = Integer.parseInt("none");
    }

    /** `Class.forName` initializes a class unless it is told not to. */
    static void byName() throws ClassNotFoundException {
        ClassLoader loader = ClassLoading.class.getClassLoader();
        System.out.println(Class.forName("ClassLoading$Derived", false, loader));
        System.out.println(Class.forName("ClassLoading$Derived", true, new Plain(loader)));
        System.out.println(Class.forName("ClassLoading$Derived"));
        System.out.println(Derived.count);
        try {
            Class.forName("ClassLoading$Broken");
        } catch (ExceptionInInitializerError e) {
            System.out.println(e.getCause());
        }
        try {
            System.out.println(Broken.count);
        } catch (NoClassDefFoundError e) {
            System.out.println(e.getMessage());
        }
    }

    static void load(ClassLoader loader, String name) {
        try {
            Class<?> found = loader.loadClass(name);
            System.out.println("loaded " + found.getName());
        } catch (ClassNotFoundException e) {
            System.out.println(e + ", cause " + e.getCause());
        }
    }

    static String kind(ClassLoader loader) {
        if (loader == null) return "none";
        String name = loader.getClass().getName();
        return loader.getName() + " " + name.substring(name.lastIndexOf('.') + 1);
    }

    static int count(Enumeration<URL> urls) {
        int count = 0;
        for (; urls.hasMoreElements(); urls.nextElement()) count++;
        return count;
    }

    public static void main(String[] args) throws IOException, ClassNotFoundException {
        byName();
        ClassLoader app = ClassLoading.class.getClassLoader();
        System.out.println(kind(app));
        System.out.println(kind(app.getParent()));
        System.out.println(kind(app.getParent().getParent()));
        System.out.println(app == ClassLoader.getSystemClassLoader());
        System.out.println(app.getParent() == ClassLoader.getPlatformClassLoader());
        System.out.println(app == Thread.currentThread().getContextClassLoader());
        System.out.println(String.class.getClassLoader());
        System.out.println(app instanceof ClassLoader);
        Object object = app;
        System.out.println(((ClassLoader) object).equals(app) + " " + object.equals("app"));
        System.out.println(ClassLoader.class.isInstance(app));

        load(app, "ClassLoading$Used");
        load(app, "java.lang.String");
        load(app, "missing.Type");
        load(app, "[I");
        load(app.getParent(), "java.util.ArrayList");
        load(app.getParent(), "ClassLoading$Used");

        Plain plain = new Plain(app);
        System.out.println(kind(plain) + " " + (plain.getParent() == app));
        System.out.println(kind(new Plain("named", null)));
        System.out.println(new Plain(null).getParent());
        load(plain, "ClassLoading$Used");
        load(plain, "missing.Type");
        load(new Plain(null), "java.lang.String");
        load(new Plain(null), "ClassLoading$Used");

        Renaming renaming = new Renaming(app);
        load(renaming, "ClassLoading$Alias");
        load(renaming, "own");
        load(renaming, "other");
        System.out.println(Class.forName("ClassLoading$Used", false, renaming).getSimpleName());
        try {
            Class.forName("missing.Type", false, app);
        } catch (ClassNotFoundException e) {
            System.out.println(e.getMessage());
        }

        System.out.println(app.getResource("missing.txt"));
        System.out.println(count(app.getResources("missing.txt")));
        System.out.println(app.getResourceAsStream("missing.txt"));
        System.out.println(plain.getResource("missing.txt"));
        System.out.println(count(plain.getResources("missing.txt")));
        try (InputStream stream = plain.getResourceAsStream("missing.txt")) {
            System.out.println(stream);
        }
        System.out.println(ClassLoader.getSystemResource("missing.txt"));
        System.out.println(count(ClassLoader.getSystemResources("missing.txt")));
        System.out.println(ClassLoader.getSystemResourceAsStream("missing.txt"));
        System.out.println(ClassLoading.class.getResource("missing.txt"));
        System.out.println(ClassLoading.class.getResourceAsStream("/missing.txt"));

        // A subclass can name the methods that it inherits.
        System.out.println(Plain.getSystemClassLoader() == app);
        System.out.println(Renaming.getPlatformClassLoader() == ClassLoader.getPlatformClassLoader());

        Thread.currentThread().setContextClassLoader(plain);
        System.out.println(Thread.currentThread().getContextClassLoader() == plain);
        System.out.println(Used.count);
    }
}
