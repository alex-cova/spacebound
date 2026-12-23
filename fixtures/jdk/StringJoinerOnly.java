import java.util.StringJoiner;

/// Explicit-admit JVM parity: `--admit java/util/StringJoiner` compiles
/// join/add/length/merge/toString without further roots.
public class StringJoinerOnly {
    public static void main(String[] args) {
        StringJoiner j = new StringJoiner(", ", "[", "]");
        j.add("a").add("b").add("c");
        System.out.println(j);
        System.out.println("len=" + j.length());
        StringJoiner e = new StringJoiner("; ");
        System.out.println("empty=" + e);
        StringJoiner m = new StringJoiner("|");
        m.merge(j);
        m.merge(e);
        System.out.println("merged=" + m);
        System.out.println("mstr=" + m.toString());
    }
}
