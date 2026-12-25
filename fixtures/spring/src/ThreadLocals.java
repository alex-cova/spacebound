import java.io.Serializable;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.Comparator;
import java.util.HexFormat;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;

/** Thread-local values, the comparators of Comparator, and HexFormat. */
public class ThreadLocals {
    static final ThreadLocal<Integer> COUNT = ThreadLocal.withInitial(() -> 10);
    static final ThreadLocal<String> NAME = new ThreadLocal<>();
    static final InheritableThreadLocal<String> ROLE =
            new InheritableThreadLocal<>() {
                protected String childValue(String p) {
                    return p + "/child";
                }
            };

    static class Holder extends ThreadLocal<List<String>> {
        protected List<String> initialValue() {
            return new ArrayList<>();
        }
    }

    public static void main(String[] a) throws Exception {
        Holder h = new Holder();
        h.get().add("m");
        COUNT.set(COUNT.get() + 1);
        NAME.set("main");
        ROLE.set("root");
        String[] out = new String[4];
        Thread[] ts = new Thread[4];
        for (int i = 0; i < 4; i++) {
            int k = i;
            ts[i] =
                    new Thread(
                            () -> {
                                for (int n = 0; n < 1000; n++) COUNT.set(COUNT.get() + k);
                                h.get().add("t" + k);
                                out[k] =
                                        COUNT.get()
                                                + " "
                                                + NAME.get()
                                                + " "
                                                + ROLE.get()
                                                + " "
                                                + h.get();
                                ROLE.set("x");
                                NAME.remove();
                            });
        }
        ROLE.set("changed");
        for (Thread t : ts) t.start();
        for (Thread t : ts) t.join();
        for (String s : out) System.out.println(s);
        System.out.println(COUNT.get() + NAME.get() + ROLE.get() + h.get());
        COUNT.remove();
        System.out.println(COUNT.get());
        for (int i = 0; i < 3000; i++) {
            ThreadLocal<byte[]> t = new ThreadLocal<>();
            t.set(new byte[1000]);
            if (i % 1000 == 0) System.gc();
        }
        System.out.println(NAME.get());
        List<String> l = new ArrayList<>(List.of("bb", "a", "ccc"));
        l.sort(Comparator.comparing(String::length));
        System.out.println(l);
        l.sort(
                Comparator.comparing((String s) -> s.length())
                        .reversed()
                        .thenComparing(Comparator.naturalOrder()));
        System.out.println(l);
        l.sort(Comparator.comparingInt(String::length));
        System.out.println(l + " " + Collections.max(l, Comparator.reverseOrder()));
        Map<String, Integer> m = new TreeMap<>(Comparator.nullsFirst(Comparator.reverseOrder()));
        m.put("a", 1);
        m.put(null, 2);
        m.put("z", 0);
        System.out.println(m);
        List<Map.Entry<String, Integer>> es = new ArrayList<>(Map.of("k", 3, "j", 1).entrySet());
        es.sort(Map.Entry.comparingByValue());
        System.out.println(es);
        System.out.println(
                HexFormat.of().formatHex(new byte[] {1, -1, 127})
                        + HexFormat.ofDelimiter(":").withUpperCase().formatHex(new byte[] {10, -6})
                        + Arrays.toString(HexFormat.of().parseHex("0aff"))
                        + HexFormat.of().toHexDigits((byte) 200)
                        + HexFormat.of().toHexDigits('A'));
        Runnable r = (Runnable & Serializable) () -> System.out.println("ser");
        r.run();
    }
}
