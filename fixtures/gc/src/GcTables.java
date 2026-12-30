import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.List;

/**
 * Runtime tables whose entries a young collection looks at only while they
 * are new: exception records (messages, causes, suppressed exceptions written
 * to old exceptions), interned strings, monitors and reflection memos.
 */
public class GcTables {
    static Object sink;

    public int alpha;
    public String beta;
    public void first() {}
    public void second() {}

    // About 32 MB of garbage per round: one young collection.
    static void churn(int rounds) {
        Object[] ring = new Object[256];
        for (int i = 0; i < rounds * 1_000_000; i++) {
            ring[i & 255] = new int[2 + (i & 3)];
        }
        sink = ring;
    }

    static void giveCause(Throwable t) {
        t.initCause(new IllegalStateException("cause " + 2));
    }

    static void suppress(Throwable t, int i) {
        t.addSuppressed(new IllegalArgumentException("suppressed " + i));
    }

    public static void main(String[] args) throws Exception {
        // An exception that is old by the time its cause and suppressed
        // exceptions, which are new, are written to it.
        // They are made in other methods, so that no slot of this frame
        // keeps them.
        RuntimeException old = new RuntimeException("old " + 1);
        churn(3);
        giveCause(old);
        churn(1);
        for (int i = 0; i < 3; i++) {
            suppress(old, i);
            churn(1);
        }
        StringBuilder suppressed = new StringBuilder();
        for (Throwable t : old.getSuppressed()) {
            suppressed.append(t.getMessage()).append(',');
        }
        System.out.println(old.getMessage() + " / " + old.getCause().getMessage() + " / "
                + old.getSuppressed().length + " " + suppressed);

        // Many young exceptions with records, most of them garbage at once.
        List<Exception> keptExceptions = new ArrayList<>();
        for (int i = 0; i < 20_000; i++) {
            Exception e = new Exception("number " + i);
            if (i % 1000 == 0) {
                keptExceptions.add(e);
            }
            if (i % 5000 == 0) {
                churn(1);
            }
        }
        churn(3);
        StringBuilder messages = new StringBuilder();
        for (Exception e : keptExceptions) {
            messages.append(e.getMessage().length());
        }
        System.out.println("exceptions " + keptExceptions.size() + " " + messages);

        // Interned strings: kept ones stay the same object, dropped ones go.
        List<String> keptNames = new ArrayList<>();
        for (int i = 0; i < 50_000; i++) {
            String s = ("name-" + i).intern();
            if (i % 500 == 0) {
                keptNames.add(s);
            }
            if (i % 10_000 == 0) {
                churn(1);
            }
        }
        churn(3);
        int same = 0;
        for (int i = 0; i < keptNames.size(); i++) {
            if (("name-" + i * 500).intern() == keptNames.get(i)) {
                same++;
            }
        }
        String fresh = new String("name-" + 1).intern();
        System.out.println("interned " + same + " of " + keptNames.size() + " " + fresh.equals("name-1"));

        // Monitors of objects that die young, and of one that is old.
        Object lock = new Object();
        churn(3);
        long total = 0;
        for (int i = 0; i < 30_000; i++) {
            Object o = new Object();
            synchronized (o) {
                total += i & 7;
            }
            synchronized (lock) {
                total++;
            }
            if (i % 10_000 == 0) {
                churn(1);
            }
        }
        synchronized (lock) {
            lock.notifyAll();
        }
        System.out.println("monitors " + total);

        // Reflection: names and members, asked for again after collections.
        StringBuilder names = new StringBuilder();
        for (int round = 0; round < 3; round++) {
            Method m = GcTables.class.getMethod("first");
            Field f = GcTables.class.getField("beta");
            names.append(GcTables.class.getName()).append(' ').append(m.getName()).append(' ').append(f.getName())
                    .append(' ');
            churn(1);
        }
        System.out.println(names.toString().trim());
    }
}
