import java.io.Closeable;
import java.io.IOException;

public class CloseSide {
    static boolean closed = false;

    static class C implements Closeable {
        public void close() {
            closed = true;
            System.out.println("user-close");
        }
    }

    public static void main(String[] args) throws IOException {
        try (C c = new C()) {
            System.out.println("in-try");
        }
        System.out.println("closed=" + closed);
    }
}
