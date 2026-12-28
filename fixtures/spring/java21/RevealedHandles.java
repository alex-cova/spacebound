import java.lang.invoke.MethodHandle;
import java.lang.invoke.MethodHandles;
import java.lang.invoke.MethodType;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.util.Arrays;
import java.util.List;

/** What a method handle says of the member that it calls. */
public class RevealedHandles {
    static int count;
    final String name = "Rome";
    int number;

    RevealedHandles() {}

    private int secret(int a) {
        return a + number;
    }

    static String join(String first, Object... more) {
        return first + Arrays.toString(more);
    }

    @Override
    public String toString() {
        return "handles";
    }

    static void show(MethodHandles.Lookup lookup, MethodHandle handle) {
        try {
            var info = lookup.revealDirect(handle);
            System.out.println(info + " | " + info.getReferenceKind() + " " + info.getDeclaringClass() + " " + info.getName()
                    + " " + info.getMethodType() + " " + info.getModifiers() + " " + info.isVarArgs());
        } catch (IllegalArgumentException e) {
            System.out.println(e.getMessage());
        }
    }

    public static void main(String[] args) throws Throwable {
        var lookup = MethodHandles.lookup();
        var secret = lookup.findVirtual(RevealedHandles.class, "secret", MethodType.methodType(int.class, int.class));
        show(lookup, secret);
        show(lookup, lookup.findStatic(RevealedHandles.class, "join", MethodType.methodType(String.class, String.class, Object[].class)));
        show(lookup, lookup.findConstructor(RevealedHandles.class, MethodType.methodType(void.class)));
        show(lookup, lookup.findVirtual(List.class, "size", MethodType.methodType(int.class)));
        show(lookup, lookup.findVirtual(RevealedHandles.class, "toString", MethodType.methodType(String.class)));
        show(lookup, lookup.findSpecial(Object.class, "toString", MethodType.methodType(String.class), RevealedHandles.class));
        show(lookup, lookup.findGetter(RevealedHandles.class, "name", String.class));
        show(lookup, lookup.findSetter(RevealedHandles.class, "number", int.class));
        show(lookup, lookup.findStaticGetter(RevealedHandles.class, "count", int.class));
        show(lookup, lookup.findStaticSetter(RevealedHandles.class, "count", int.class));
        show(lookup, MethodHandles.insertArguments(secret, 1, 2));
        show(lookup, MethodHandles.identity(String.class));
        System.out.println(MethodHandles.reflectAs(Method.class, secret));
        System.out.println(lookup.revealDirect(lookup.findConstructor(RevealedHandles.class, MethodType.methodType(void.class))).reflectAs(Constructor.class, lookup));
        System.out.println(lookup.revealDirect(lookup.findGetter(RevealedHandles.class, "name", String.class)).reflectAs(Field.class, lookup));
        try {
            MethodHandles.publicLookup().revealDirect(secret);
        } catch (IllegalArgumentException e) {
            System.out.println(e.getCause().getClass());
        }
        try {
            MethodHandles.reflectAs(Field.class, secret);
        } catch (ClassCastException e) {
            System.out.println("ClassCastException");
        }
    }
}
