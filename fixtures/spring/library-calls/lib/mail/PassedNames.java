package mail;

import java.lang.reflect.Method;
import java.util.List;

/** Methods that are found by a name which passes through other methods first. */
public class PassedNames {
    interface Finder {
        Method find(Object target, String name, Class<?>... parameters) throws NoSuchMethodException;
    }

    static class PublicFinder implements Finder {
        @Override public Method find(Object target, String name, Class<?>... parameters) throws NoSuchMethodException {
            return target.getClass().getMethod(name, parameters);
        }
    }

    public static class Listener {
        public String opened(String session) { return "opened " + session; }
        public String closed(long number, String reason) { return "closed " + number + " " + reason; }
        public static String version() { return "version 2"; }
    }

    public static class Quiet {
        public String opened(String session) { return "quiet"; }
    }

    private final Finder finder = new PublicFinder();

    private Object call(long number, String name, Object target, Object... arguments) throws Exception {
        Class<?>[] types = new Class<?>[arguments.length];
        for (int i = 0; i < types.length; i++) {
            types[i] = arguments[i] instanceof Long ? long.class : arguments[i].getClass();
        }
        return number + ": " + finder.find(target, name, types).invoke(target, arguments);
    }

    public static void main(String[] args) throws Exception {
        PassedNames names = new PassedNames();
        for (Object target : List.of(new Listener(), new Quiet())) {
            System.out.println(names.call(1, "opened", target, "a"));
        }
        System.out.println(names.call(2, "closed", new Listener(), 7L, "late"));
        System.out.println(names.call(3, "version", new Listener()));
        try {
            names.call(4, "closed", new Quiet(), 7L, "late");
        } catch (NoSuchMethodException e) {
            System.out.println("no " + e.getMessage());
        }
    }
}
