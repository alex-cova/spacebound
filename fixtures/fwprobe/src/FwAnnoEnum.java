import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.reflect.Method;

/** An annotation with an enum constant. */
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
        Tagged a = m.getAnnotation(Tagged.class);
        System.out.println("anno=" + a + " " + (a.value() == Kind.FIRST));
    }
}
