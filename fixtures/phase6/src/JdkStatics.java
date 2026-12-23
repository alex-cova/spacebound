import java.util.Collections;
import java.util.List;

/** Void.class, Collections empties, and compiling System stream getstatics. */
public final class JdkStatics {
    static void touchSystemStreams() {
        Object err = System.err;
        Object in = System.in;
        Object out = System.out;
        if (err == out && in == out) {
            return;
        }
    }

    public static void main(String[] args) {
        touchSystemStreams();
        Class<?> vc = Void.class;
        List<?> empty = Collections.EMPTY_LIST;
        System.out.println(vc.getName());
        System.out.println(Collections.EMPTY_LIST == empty ? "empty-singleton" : "diff");
    }
}