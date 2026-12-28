import java.io.InputStream;
import java.util.Arrays;

/** The archive itself and its members must both remain readable. */
public class NestedResources {
    public static void main(String[] args) throws Exception {
        for (String name : new String[]{"BOOT-INF/lib/inner.jar", "message", "empty", "message"}) {
            try (InputStream in = NestedResources.class.getResourceAsStream("/" + name)) {
                byte[] bytes = in.readAllBytes();
                System.out.println(name + " " + bytes.length + " " + Arrays.hashCode(bytes));
            }
        }
    }
}
