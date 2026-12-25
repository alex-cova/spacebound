import java.lang.reflect.Method;

public class FwClassQueryMethodTP {
    public void target() {}

    public static void main(String[] a) throws Exception {
        Method m = FwClassQueryMethodTP.class.getDeclaredMethod("target", new Class[0]);
        System.out.println(m.getTypeParameters().length);
    }
}
