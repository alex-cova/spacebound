import java.lang.invoke.MethodHandle;
import java.lang.invoke.MethodHandles;
import java.lang.invoke.MethodType;

public class MhInvoke {
    public static void main(String[] args) throws Throwable {
        MethodHandle mh = MethodHandles.lookup().findStatic(
                MhInvoke.class, "add", MethodType.methodType(int.class, int.class, int.class));
        int v = (int) mh.invokeExact(2, 3);
        System.out.println("sum=" + v);
    }
    static int add(int a, int b) { return a + b; }
}
