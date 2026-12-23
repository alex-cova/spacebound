import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.reflect.Method;

/** Enum members are out of the annotation subset: the query throws loudly. */
public class FwAnnoEnum {
    public enum Kind {
        FIRST,
        SECOND
    }

    @Retention(RetentionPolicy.RUNTIME)
    public @interface Tagged {
        Kind value();
    }

    public static class Handler {
        @Tagged(Kind.FIRST)
        public String go(String name) {
            return "go " + name;
        }
    }

    public static void main(String[] args) throws Exception {
        Method m = Handler.class.getDeclaredMethod("go", String.class);
        try {
            Object a = m.getAnnotation(Tagged.class);
            System.out.println("anno=" + a);
        } catch (IllegalStateException e) {
            System.out.println("LOUD:" + e.getMessage());
        }
    }
}
