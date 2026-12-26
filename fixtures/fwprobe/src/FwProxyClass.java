import java.lang.reflect.Proxy;

public class FwProxyClass {
    @SuppressWarnings("deprecation")
    public static void main(String[] a) {
        // Every proxy of the image has the same class: loud, never silent.
        System.out.println(Proxy.getProxyClass(FwProxyClass.class.getClassLoader(), Runnable.class));
    }
}
