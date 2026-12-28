import java.lang.reflect.InaccessibleObjectException;
import java.lang.reflect.Method;

/** Netty looks for the methods of the JDK's own `Unsafe` by name, and does without them if it may not call them. */
public class UnsafeMembers {
    public static void main(String[] args) throws Exception {
        Class<?> type = Class.forName("jdk.internal.misc.Unsafe");
        for (Method method : new Method[] {
            type.getDeclaredMethod("allocateUninitializedArray", Class.class, int.class),
            type.getDeclaredMethod("getInt", Object.class, long.class),
        }) {
            System.out.println(method);
            try {
                method.setAccessible(true);
                System.out.println("may be called");
            } catch (InaccessibleObjectException e) {
                System.out.println(e.getMessage().replaceAll("@.*", ""));
            }
            try {
                method.invoke(null, new Object[method.getParameterCount()]);
            } catch (IllegalAccessException | NullPointerException e) {
                System.out.println(e.getClass().getName());
            }
        }
    }
}
