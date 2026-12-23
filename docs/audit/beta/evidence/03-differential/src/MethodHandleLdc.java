import java.lang.invoke.MethodHandle;
import java.lang.invoke.MethodHandles;
import java.lang.invoke.MethodType;

public class MethodHandleLdc {
    public static void main(String[] args) throws Throwable {
        MethodHandles.Lookup lookup = MethodHandles.lookup();
        MethodHandle mh = lookup.findStatic(MethodHandleLdc.class, "tgt", MethodType.methodType(String.class));
        System.out.println("mh=" + mh.invoke());
    }
    static String tgt() { return "ok"; }
}
