import java.lang.reflect.Proxy;
import java.util.Arrays;

public class FwProxyClass {
    public interface A {
        String a();
    }

    public interface B {
        int b();
    }

    public static void main(String[] args) throws Exception {
        ClassLoader loader = FwProxyClass.class.getClassLoader();
        Class<?> one = Proxy.getProxyClass(loader, A.class);
        Class<?> same = Proxy.getProxyClass(loader, A.class);
        System.out.println("same=" + (one == same));
        System.out.println("proxy=" + Proxy.isProxyClass(one) + " interface=" + one.isInterface()
            + " super=" + one.getSuperclass().getName());
        System.out.println("ifaces=" + Arrays.toString(one.getInterfaces()).replaceAll("\\$Proxy[0-9]+", "\\$ProxyN"));
        System.out.println("name=" + one.getName().replaceAll("\\$Proxy[0-9]+$", "\\$ProxyN"));
        Object p = Proxy.newProxyInstance(loader, new Class<?>[] {A.class}, (proxy, method, args1) -> "x");
        System.out.println("instance=" + (one == p.getClass()) + " " + ((A) p).a());
        System.out.println("handler=" + (Proxy.getInvocationHandler(p) != null));
        try {
            Proxy.getProxyClass(loader, String.class);
        } catch (Exception e) {
            System.out.println("not-iface=" + e.getClass().getName());
        }
        try {
            Proxy.getProxyClass(loader, A.class, A.class);
        } catch (Exception e) {
            System.out.println("dup=" + e.getClass().getName());
        }
    }
}
