import java.util.Arrays;
import java.util.function.Function;
import java.util.function.ToIntFunction;

/** Calls that reach the JDK's own Enum bodies, and fields that shadow Enum's. */
public class EnumDispatch {
    interface Named { String name(); }

    enum Plain implements Named { A, B }

    enum Shadow {
        X("x1"),
        Y("y1");

        final String name;
        final int ordinal;
        private final int hash = 3;
        private final long wide = 9;

        Shadow(String name) {
            this.name = name;
            this.ordinal = name.length() + 40;
        }

        String describe() {
            return name + ":" + ordinal + ":" + hash + ":" + wide + ":" + name() + ":" + ordinal();
        }
    }

    static <T extends Enum<T>> String generic(T t) {
        return t.name() + t.ordinal() + t.compareTo(t) + t.toString() + t.equals(t);
    }

    public static void main(String[] args) {
        Named named = Plain.B;
        System.out.println(named.name());
        Comparable<Plain> comparable = Plain.A;
        System.out.println(comparable.compareTo(Plain.B));
        System.out.println(generic(Plain.B));

        Function<Plain, String> name = Plain::name;
        ToIntFunction<Plain> ordinal = Plain::ordinal;
        Function<String, Plain> parse = Plain::valueOf;
        System.out.println(name.apply(Plain.B) + ordinal.applyAsInt(Plain.B) + parse.apply("A"));

        Plain[] sorted = {Plain.B, Plain.A};
        Arrays.sort(sorted);
        System.out.println(sorted[0] + " " + sorted[1]);

        for (Shadow s : Shadow.values()) {
            System.out.println(s.describe() + " " + s);
        }
        System.out.println(Shadow.valueOf("Y").name);
    }
}
