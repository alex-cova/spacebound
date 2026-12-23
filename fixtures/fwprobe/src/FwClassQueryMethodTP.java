import java.lang.reflect.Method;

public class FwClassQueryMethodTP {
    public void target() {}

    public static void main(String[] a) throws Exception {
        // Method type variables need the Signature attribute: loud, never silent.
        Method m = FwClassQueryMethodTP.class.getDeclaredMethod("target", new Class[0]);
        System.out.println(m.getTypeParameters().length);
    }
}
