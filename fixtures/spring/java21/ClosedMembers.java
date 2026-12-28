import java.lang.reflect.AccessibleObject;
import java.lang.reflect.InaccessibleObjectException;
import java.lang.reflect.InvocationTargetException;
import java.util.ArrayList;
import java.util.List;

/** Which members of the JDK a program may open by reflection. */
public class ClosedMembers {
    private int own = 5;

    private static void open(String name, AccessibleObject member) {
        String tried = member.trySetAccessible() + " " + member.isAccessible();
        member.setAccessible(false);
        try {
            member.setAccessible(true);
            System.out.println(name + ": " + tried + ", opened");
        } catch (InaccessibleObjectException e) {
            System.out.println(name + ": " + tried + ", " + e.getMessage().replaceAll("@.*", ""));
        }
    }

    public static void main(String[] args) throws Exception {
        open("own field", ClosedMembers.class.getDeclaredField("own"));
        open("public method of a public class", String.class.getMethod("length"));
        open("private field", ArrayList.class.getDeclaredField("size"));
        open("private method", String.class.getDeclaredMethod("indexOfNonWhitespace"));
        open("protected method", ClassLoader.class.getDeclaredMethod("defineClass", String.class, byte[].class, int.class, int.class));
        open("protected static method", ClassLoader.class.getDeclaredMethod("registerAsParallelCapable"));
        open("public constructor", ArrayList.class.getConstructor(int.class));
        open("method of a hidden class", List.of(1).getClass().getMethod("size"));
        open("constructor of a hidden class", Class.forName("java.util.ArrayList$Itr").getDeclaredConstructors()[0]);
        open("internal package", Class.forName("jdk.internal.misc.Unsafe").getDeclaredMethod("getUnsafe"));
        open("open package", Class.forName("sun.misc.Unsafe").getDeclaredField("theUnsafe"));

        // Without that, the rules of the language hold.
        for (Object target : new Object[] {new ArrayList<>(List.of(1, 2)), List.of(1, 2)}) {
            try {
                System.out.println(target.getClass().getMethod("size").invoke(target));
            } catch (IllegalAccessException | InvocationTargetException e) {
                System.out.println(e.getMessage());
            }
        }
        try {
            System.out.println(Class.forName("jdk.internal.misc.Unsafe").getMethod("getUnsafe").invoke(null) != null);
        } catch (IllegalAccessException e) {
            System.out.println(e.getMessage().replaceAll("@.*", ""));
        }
        Object entry = java.util.Map.of("k", 1).entrySet().iterator().next();
        try {
            System.out.println(entry.getClass().getMethod("getKey").invoke(entry));
        } catch (IllegalAccessException e) {
            System.out.println(e.getMessage());
        }
        System.out.println(java.util.Map.Entry.class.getMethod("getKey").invoke(entry));
        ArrayList<String> all = new ArrayList<>(List.of("a"));
        try {
            System.out.println(ArrayList.class.getDeclaredField("size").get(all));
        } catch (IllegalAccessException e) {
            System.out.println(e.getMessage());
        }
    }
}
