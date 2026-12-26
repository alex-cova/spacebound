import java.lang.reflect.Constructor;
import java.lang.reflect.Method;

/** `null` in place of an empty list of types or arguments. */
public class NoParameters {
    public NoParameters() {
    }

    public static String hello() {
        return "hello";
    }

    public static String one(String text) {
        return text;
    }

    public static void main(String[] args) throws Exception {
        Class<?>[] none = null;
        Object[] nothing = null;
        Method found = NoParameters.class.getMethod("hello", none);
        System.out.println(found + " " + found.invoke(null, nothing));
        System.out.println(NoParameters.class.getDeclaredMethod("hello", none).equals(found));
        Constructor<?> made = NoParameters.class.getConstructor(none);
        System.out.println(made + " " + (made.newInstance(nothing) != null));
        System.out.println(NoParameters.class.getDeclaredConstructor(none).equals(made));
        try {
            NoParameters.class.getMethod("one", none);
        } catch (NoSuchMethodException e) {
            System.out.println(e.getMessage());
        }
        try {
            NoParameters.class.getMethod("one", String.class).invoke(null, nothing);
        } catch (IllegalArgumentException e) {
            System.out.println(e.getMessage());
        }
    }
}
