import java.lang.invoke.MethodHandle;
import java.lang.invoke.MethodHandles;
import java.lang.invoke.MethodType;
import java.lang.invoke.VarHandle;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;

/** Static methods found by a constant name in a class that the call does not name, such as the fences of VarHandle. */
public class NamedStatics {
    static int value;

    private static Class<?> same(Class<?> type) {
        return type;
    }

    static int twice(int number) {
        return 2 * number;
    }

    static int thrice(int number) {
        return 3 * number;
    }

    public static void main(String[] args) throws Throwable {
        MethodHandles.Lookup lookup = MethodHandles.lookup();
        Method full = VarHandle.class.getMethod("fullFence");
        full.invoke(null);
        System.out.println(full + " " + Modifier.isStatic(full.getModifiers()));
        MethodHandle acquire = lookup.findStatic(VarHandle.class, "acquireFence", MethodType.methodType(void.class));
        value = 4;
        acquire.invokeExact();
        System.out.println(acquire.type() + " " + value);
        MethodHandle store = lookup.findStatic(VarHandle.class, "storeStoreFence", MethodType.methodType(void.class));
        store.invoke();
        // The class passes through a method and a variable, and has only its name here.
        Class<?> found = same(Class.forName("java.lang.invoke.VarHandle"));
        lookup.findStatic(found, "releaseFence", MethodType.methodType(void.class)).invoke();
        Class<?> own = same(NamedStatics.class);
        System.out.println((int) lookup.findStatic(own, "twice", MethodType.methodType(int.class, int.class)).invoke(4));
        System.out.println(own.getDeclaredMethod("thrice", int.class).invoke(null, 5));
        Runnable fence = VarHandle::fullFence;
        fence.run();
        System.out.println("done");
    }
}
