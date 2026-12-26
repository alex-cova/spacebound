import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;

/** Methods that a program finds by looking through all those of an object it knows nothing about. */
public class NamedMethods {
    public abstract static class Settings {
        public Object lookup(String name) {
            return "a setting " + name;
        }
    }

    public static class Fast extends Settings {
        @Override
        public Object lookup(String name) {
            return "fast " + super.lookup(name);
        }

        public String never(String name) {
            return name;
        }
    }

    public static class Slow extends Settings {
        public int count() {
            return 3;
        }
    }

    static Object read(Object from, String name) throws Exception {
        for (Method method : from.getClass().getMethods()) {
            if ("lookup".equals(method.getName()) && method.getParameterCount() == 1) {
                return method.invoke(from, name);
            }
        }
        return null;
    }

    static Object count(Object of) throws IllegalAccessException, InvocationTargetException {
        for (Method method : of.getClass().getMethods()) {
            if (method.getName().equals("count")) {
                return method.invoke(of);
            }
        }
        return null;
    }

    public static void main(String[] args) throws Exception {
        System.out.println(read(new Fast(), "one"));
        System.out.println(read(new Slow(), "two"));
        System.out.println(read("a text", "three"));
        System.out.println(count(new Fast()) + " " + count(new Slow()));
    }
}
