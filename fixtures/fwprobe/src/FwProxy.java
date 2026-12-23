import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;

/** Dynamic proxy driven through reflection: invoke handler via Method. */
public class FwProxy {
    public interface Greet {
        String hi(String name);
    }

    public static class H implements InvocationHandler {
        @Override
        public Object invoke(Object proxy, Method method, Object[] args) {
            if (method != null && "hi".equals(method.getName())) {
                return "hi-" + args[0];
            }
            return null;
        }
    }

    static void show(String tag, Object v) {
        System.out.println(tag + "=" + v);
    }

    static void showErr(String tag, Exception e) {
        System.out.println(tag + "=" + e.getClass().getName());
    }

    public static void main(String[] args) throws Exception {
        Object proxy =
            Proxy.newProxyInstance(
                Greet.class.getClassLoader(), new Class<?>[] {Greet.class}, new H());
        // Direct call baseline (covered by ProxyDemo).
        show("direct", ((Greet) proxy).hi("ann"));
        // Reflective call through the interface Method object.
        Method m = Greet.class.getMethod("hi", String.class);
        try {
            show("reflect", m.invoke(proxy, "bob"));
        } catch (Exception e) {
            showErr("reflect", e);
        }
        // Reflective call on the handler itself.
        Method hm = H.class.getDeclaredMethod("invoke", Object.class, Method.class, Object[].class);
        try {
            show("handler", hm.invoke(new H(), proxy, m, new Object[] {"cat"}));
        } catch (Exception e) {
            showErr("handler", e);
        }
    }
}
