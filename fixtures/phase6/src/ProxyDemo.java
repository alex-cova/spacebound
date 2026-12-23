import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;

/** Closed-image dynamic proxy via InvocationHandler. */
public final class ProxyDemo implements InvocationHandler {
  @Override
  public Object invoke(Object proxy, Method method, Object[] args) {
    if (method != null && "hi".equals(method.getName())) {
      return "hi-" + args[0];
    }
    return null;
  }

  public static void main(String[] args) {
    ProxyDemo handler = new ProxyDemo();
    Greet proxy =
        (Greet)
            Proxy.newProxyInstance(
                Greet.class.getClassLoader(),
                new Class<?>[] {Greet.class},
                handler);
    System.out.println(proxy.hi("bob"));
  }
}