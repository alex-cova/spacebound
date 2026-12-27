import java.io.File;
import java.lang.reflect.Type;

/** The v10 "still must-fix" interface-call probes, on current main. */
public class InterfaceCalls {
    static <T extends Comparable<T>> T max(T a, T b) {
        return a.compareTo(b) >= 0 ? a : b;
    }

    static <T extends Comparable<T>> int cmp(T a, T b) {
        return a.compareTo(b);
    }

    static String seq(CharSequence a, Object b) {
        return a.equals(b) + " " + (a.hashCode() == b.hashCode()) + " " + a.toString();
    }

    public static void main(String[] args) {
        // Comparable.compareTo, toString, equals, hashCode through generics.
        System.out.println(max(3, 4) + " " + max("a", "b") + " " + max(3L, 2L) + " "
                + max(1.5, 2.5) + " " + max('a', 'b') + " " + max(true, false));
        System.out.println(max(new File("a"), new File("b")));
        System.out.println(cmp(5, 9) + " " + cmp("a", "abcd") + " " + cmp(1.0, Double.NaN) + " "
                + cmp(0.0, -0.0));
        Comparable<String> c = "x";
        System.out.println(c.toString() + " " + c.hashCode() + " " + c.equals("x") + " " + c.equals("y"));
        // equals and hashCode through CharSequence.
        StringBuilder sb = new StringBuilder("built");
        System.out.println(seq("abc", "abc") + " | " + seq(sb, sb) + " | " + seq("abc", "abd"));
        // Type.getTypeName on Class objects.
        Type t = String.class;
        System.out.println(t.getTypeName() + " " + t.toString());
        t = int[].class;
        System.out.println(t.getTypeName());
        System.out.println(String[].class.getTypeName() + " " + void.class.getTypeName());
    }
}
