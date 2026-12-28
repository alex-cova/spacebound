import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.ObjectInputStream;
import java.io.ObjectOutputStream;
import java.io.ObjectStreamClass;
import java.io.Serializable;
import java.lang.invoke.MethodType;
import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.util.Arrays;
import java.util.HexFormat;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/** Proxies and method types in object streams. */
public class ProxyObjects {
    interface Shape extends Serializable {
        double area();

        String name(String prefix);
    }

    static class Handler implements InvocationHandler, Serializable {
        private static final long serialVersionUID = 3;
        final Map<String, Object> answers = new LinkedHashMap<>();

        public Object invoke(Object proxy, Method method, Object[] args) {
            Object found = answers.get(method.getName());
            return args == null ? found : found + Arrays.toString(args);
        }
    }

    public static void main(String[] args) throws Exception {
        var handler = new Handler();
        handler.answers.put("area", 2.5);
        handler.answers.put("name", "square");
        handler.answers.put("toString", "proxy");
        var shape = (Shape) Proxy.newProxyInstance(
                ProxyObjects.class.getClassLoader(), new Class<?>[] {Shape.class, Runnable.class}, handler);
        var bytes = new ByteArrayOutputStream();
        try (var out = new ObjectOutputStream(bytes)) {
            out.writeObject(List.of(shape, shape));
            out.writeObject(MethodType.methodType(int.class, String.class));
        }
        System.out.println(HexFormat.of().formatHex(bytes.toByteArray()));
        try (var in = new ObjectInputStream(new ByteArrayInputStream(bytes.toByteArray()))) {
            var both = (List<?>) in.readObject();
            var read = (Shape) both.get(0);
            System.out.println(read.area() + " " + read.name("x") + " " + read);
            System.out.println(both.get(0) == both.get(1));
            System.out.println(read instanceof Runnable);
            System.out.println(Proxy.isProxyClass(read.getClass()) + " " + (read.getClass() == shape.getClass()));
            System.out.println(in.readObject());
        }
        var described = ObjectStreamClass.lookup(shape.getClass());
        System.out.println(described.getSerialVersionUID() + " " + described.getFields().length);
    }
}
