import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.reflect.Method;

/** A `Class` member naming a type outside the image throws loudly at query time. */
public class FwAnnoMissingMember {
    @Retention(RetentionPolicy.RUNTIME)
    public @interface Needs {
        Class<?> value();
    }

    public static class Handler {
        @Needs(lib.Missing.class)
        public String go(String name) {
            return "go " + name;
        }
    }

    public static void main(String[] args) throws Exception {
        Method m = Handler.class.getDeclaredMethod("go", String.class);
        try {
            Object a = m.getAnnotation(Needs.class);
            System.out.println("anno=" + a);
        } catch (TypeNotPresentException e) {
            System.out.println("TNP:" + e.getMessage());
        }
    }
}
