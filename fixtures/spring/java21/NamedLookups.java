import java.lang.invoke.MethodHandle;
import java.lang.invoke.MethodHandles;
import java.lang.invoke.MethodType;
import java.lang.reflect.Array;
import java.util.List;

/** Method handles for methods of the JDK that only a text names, and the supertypes of its best known classes. */
public class NamedLookups {
    public static void main(String[] args) throws Throwable {
        MethodHandle manager = MethodHandles.lookup().findStatic(System.class, "getSecurityManager", MethodType.methodType(SecurityManager.class));
        System.out.println(manager + " " + manager.invoke());
        MethodHandle processors = MethodHandles.publicLookup().findVirtual(Runtime.class, "availableProcessors", MethodType.methodType(int.class));
        System.out.println(processors + " " + ((int) processors.invoke(Runtime.getRuntime()) > 0));
        try {
            System.out.println(MethodHandles.lookup().findStatic(System.class, "noSuchMethod", MethodType.methodType(void.class)));
        } catch (NoSuchMethodException e) {
            System.out.println(e.getMessage());
        }
        for (Class<?> type : new Class<?>[] {
                System.class, Array.class, Runtime.class, Math.class, Thread.class, String.class, Integer.class, ThreadLocal.class, Enum.class,
                Throwable.class, StringBuilder.class, Module.class, ClassLoader.class, Record.class, Character.class, Void.class, Object.class}) {
            System.out.println(type + " " + type.getSuperclass() + " " + List.of(type.getInterfaces()) + " " + type.getModifiers());
        }
    }
}
