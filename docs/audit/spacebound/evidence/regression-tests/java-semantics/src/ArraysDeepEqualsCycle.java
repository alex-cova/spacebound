// Recursion inside JDK methods that the runtime has in C must end in a catchable
// StackOverflowError, as on the JVM: a self-containing array and a very deeply
// nested one for Arrays.deepEquals, deepHashCode and deepToString.
import java.util.*;

public class ArraysDeepEqualsCycle {
    static void t(String name, Runnable r) {
        try {
            r.run();
            System.out.println(name + " = returned");
        } catch (StackOverflowError e) {
            System.out.println(name + " = StackOverflowError");
        }
    }

    public static void main(String[] args) {
        Object[] a = new Object[1], b = new Object[1];
        a[0] = a;
        b[0] = b;
        t("deepHashCode cycle", () -> Arrays.deepHashCode(a));
        t("deepEquals cycle", () -> Arrays.deepEquals(a, b));
        Object[] deep = new Object[0];
        for (int i = 0; i < 1_000_000; i++) deep = new Object[]{deep};
        Object[] d = deep;
        t("deepToString 1M deep", () -> Arrays.deepToString(d));
    }
}
