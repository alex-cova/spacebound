import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.reflect.Method;

/** Annotation-driven dispatch: route by @Route value (P1: annotations). */
public class FwAnno {
    @Retention(RetentionPolicy.RUNTIME)
    public @interface Route {
        String value();
    }

    public static class Handler {
        @Route("/hi")
        public String hi(String name) {
            return "hi " + name;
        }

        @Route("/bye")
        public String bye(String name) {
            return "bye " + name;
        }

        public String unrouted(String name) {
            return "unrouted " + name;
        }
    }

    static void show(String tag, Object v) {
        System.out.println(tag + "=" + v);
    }

    public static void main(String[] args) throws Exception {
        Class<?> h = Handler.class;
        Object target = h.getDeclaredConstructor().newInstance();
        String[] paths = {"/hi", "/bye", "/missing"};
        for (String path : paths) {
            boolean found = false;
            for (Method m : h.getDeclaredMethods()) {
                Route r = m.getAnnotation(Route.class);
                if (r != null && r.value().equals(path)) {
                    show("route" + path, m.invoke(target, "bob"));
                    found = true;
                }
            }
            if (!found) {
                show("route" + path, "NO-ROUTE");
            }
        }
    }
}
