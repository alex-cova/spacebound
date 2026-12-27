import java.util.ArrayList;
import java.util.List;

/** Which strings are the same object: literals are, computed ones are not. */
public class GcStrings {
    static final String CONSTANT = "constant";

    static class Other {
        static String literal() { return "shared"; }
        static final String CONSTANT = "con" + "stant";
    }

    enum Color { RED }
    record Point(int x, String name) {}

    static String again() { return "again"; }

    static void show(String what, boolean same) { System.out.println(what + " " + same); }

    public static void main(String[] args) throws Exception {
        int n = args.length + 7;
        show("literal of two classes", "shared" == Other.literal());
        show("constant expression", CONSTANT == Other.CONSTANT);
        show("literal twice", again() == again());
        show("new String", new String("shared") == "shared");
        show("new String interned", new String("shared").intern() == "shared");
        show("int text", Integer.toString(n) == Integer.toString(n));
        show("int text and literal", Integer.toString(n) == "7");
        show("int text interned", Integer.toString(n).intern() == "7");
        show("long text", Long.toString(n) == Long.toString(n));
        show("double text", Double.toString(n) == Double.toString(n));
        show("char text", String.valueOf((char) ('a' + n)) == String.valueOf((char) ('a' + n)));
        show("boolean text", String.valueOf(n > 0) == "true");
        show("null text", String.valueOf((Object) null) == "null");
        show("hex text", Integer.toHexString(n) == Integer.toHexString(n));
        show("concatenation", ("a" + n) == ("a" + n));
        show("builder", new StringBuilder("a").append(n).toString() == "a7");
        show("empty substring", "abc".substring(3) == "");
        show("class name", String.class.getName() == String.class.getName());
        show("enum name", Color.RED.name() == "RED");
        show("exception message", new IllegalStateException("shared").getMessage() == "shared");
        // Interned before a literal with the same text runs.
        String early = ("ear" + "ly".substring(0, n - 5)).intern();
        List<Object> garbage = new ArrayList<>();
        for (int i = 0; i < 3; i++) { System.gc(); garbage.add(new byte[1000]); }
        show("interned before the literal", early == "early");
        early = null;
        for (int i = 0; i < 3; i++) { System.gc(); garbage.add(new int[500]); }
        show("still after collections", ("ear" + "ly".substring(0, n - 5)).intern() == "early");
        System.out.println(new Point(n, "p") + " " + Integer.MIN_VALUE + " " + Long.MIN_VALUE + " " + Long.MAX_VALUE + " " + 0 + " " + -n);
        System.out.println(new StringBuilder().append(Integer.MIN_VALUE).append(' ').append(Long.MIN_VALUE).append(' ').append(0L).append(-1));
        // Threads that run the same literals for the first time.
        String[][] seen = new String[8][];
        Thread[] threads = new Thread[seen.length];
        for (int t = 0; t < threads.length; t++) {
            int id = t;
            threads[t] = new Thread(() -> seen[id] = new String[] {"first one", "first two", "first three", "first four"});
            threads[t].start();
        }
        for (Thread t : threads) t.join();
        boolean same = true;
        for (String[] s : seen) for (int i = 0; i < s.length; i++) same &= s[i] == seen[0][i];
        show("literals of threads", same);
    }
}
