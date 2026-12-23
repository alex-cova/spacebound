import com.example.lib.Foo;
import java.lang.reflect.Method;

/** An annotation whose type is not in the image is skipped, like the JVM. */
public class FwAnnoMissing {
    public static class Handler {
        @Foo("/x")
        public String go(String name) {
            return "go " + name;
        }
    }

    public static void main(String[] args) throws Exception {
        Method m = Handler.class.getDeclaredMethod("go", String.class);
        System.out.println("count=" + m.getAnnotations().length);
    }
}
