import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.reflect.Method;

/** CLASS retention (explicit and defaulted) stays invisible at run time. */
public class FwAnnoClass {
    public @interface DefaultRetention {
        String value();
    }

    @Retention(RetentionPolicy.CLASS)
    public @interface ClassRetention {
        String value();
    }

    public static class Handler {
        @DefaultRetention("/a")
        @ClassRetention("/b")
        public String go(String name) {
            return "go " + name;
        }
    }

    public static void main(String[] args) throws Exception {
        Method m = Handler.class.getDeclaredMethod("go", String.class);
        System.out.println("default=" + m.getAnnotation(DefaultRetention.class));
        System.out.println("explicit=" + m.getAnnotation(ClassRetention.class));
        System.out.println("present=" + m.isAnnotationPresent(DefaultRetention.class));
        System.out.println("count=" + m.getAnnotations().length);
    }
}
