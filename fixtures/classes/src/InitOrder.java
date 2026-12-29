import java.util.ArrayList;
import java.util.List;

/**
 * Class initialization as seen from code of the class being initialized and
 * of its subclasses: order, failures, recursion and a second thread. Code of
 * a class may skip the guards of that class, its superclasses and the
 * interfaces they initialize; uses from other classes keep theirs.
 */
public class InitOrder {
    static final List<String> log = new ArrayList<>();

    static void note(String s) {
        log.add(s);
    }

    interface WithDefault {
        int TAG = tag("WithDefault");

        default int id() {
            return TAG;
        }
    }

    interface NoDefault {
        int TAG = tag("NoDefault");

        int plain();
    }

    static int tag(String name) {
        note("init " + name);
        return name.length();
    }

    static class Base implements WithDefault, NoDefault {
        static int baseCount = tag("Base");
        static int calls;

        static int baseStatic(int x) {
            calls++;
            return x + baseCount;
        }

        int baseInstance() {
            return baseStatic(1) + id();
        }

        public int plain() {
            return 1;
        }
    }

    static class Derived extends Base {
        static final int[] TABLE;
        static int derivedCount = tag("Derived");

        static {
            TABLE = new int[8];
            for (int i = 0; i < TABLE.length; i++) TABLE[i] = fill(i);
        }

        // Called by the initializer: sees the partly written class.
        static int fill(int i) {
            return i == 0 ? derivedCount : TABLE[i - 1] + i;
        }

        static int down(int d) {
            return d == 0 ? TABLE[7] : down(d - 1) + 1;
        }

        int both() {
            return down(3) + baseStatic(2) + baseCount + derivedCount + baseInstance();
        }
    }

    static class Bad {
        static int value = broken();

        static int broken() {
            note("init Bad");
            int zero = log.size() - log.size();
            return 10 / zero;
        }

        static int get() {
            return value + self();
        }

        static int self() {
            return value;
        }
    }

    static class BadChild extends Bad {
        static int child = 1;

        static int get() {
            return child + value;
        }
    }

    static class Ping {
        static int ping = tag("Ping") + Pong.pong;

        static int seen() {
            return ping;
        }
    }

    static class Pong {
        // Ping is being initialized by this thread: its field is still 0.
        static int pong = tag("Pong") + Ping.seen() * 100 + 7;
    }

    static class Slow {
        static int value;
        static final Thread other;
        static final int[] seen = new int[2];

        static {
            note("init Slow begins");
            other = new Thread(() -> {
                // Blocks until the initializer below finishes.
                seen[0] = Slow.read();
                seen[1] = new Slow().instanceRead();
            });
            other.start();
            sleep(100);
            value = 42;
            note("init Slow ends");
        }

        static int read() {
            return value + twice();
        }

        static int twice() {
            return value * 2;
        }

        int instanceRead() {
            return read() + value;
        }
    }

    // An instance escapes to another thread while its class is initialized.
    // Its instance method has no guard on the way in, so its first use of a
    // static of the class has to wait like on the JVM.
    static class Escape implements Runnable {
        static int value;
        static final Thread other;
        static int seen;

        static {
            other = new Thread(new Escape());
            other.start();
            sleep(100);
            value = 5;
        }

        public void run() {
            seen = read();
        }

        static int read() {
            return value * 3;
        }
    }

    // Base2's initializer initializes its subclass, so Sub2 is initialized
    // while Base2 is not yet. Another thread that uses Sub2 then has to wait
    // for Base2 at the first use of a Base2 static.
    static class Base2 {
        static final Sub2 FIRST = new Sub2();
        static final Thread other;
        static int seen;
        static int ready;

        static {
            other = new Thread(InitOrder::useSub2);
            other.start();
            sleep(100);
            ready = 9;
        }
    }

    static class Sub2 extends Base2 {
        static int own = 2;

        static int sum() {
            return own + ready;
        }
    }

    static void useSub2() {
        Base2.seen = Sub2.sum();
    }

    static void sleep(long ms) {
        try {
            Thread.sleep(ms);
        } catch (InterruptedException e) {
            throw new IllegalStateException(e);
        }
    }

    public static void main(String[] args) throws Exception {
        note("main");
        // An interface without defaults is not initialized by its implementer.
        Derived d = new Derived();
        note("Derived.down " + Derived.down(5));
        note("both " + d.both());
        note("NoDefault.TAG " + NoDefault.TAG);

        for (int i = 0; i < 3; i++) {
            try {
                note("Bad.get " + Bad.get());
            } catch (Throwable t) {
                note(i + " " + t.getClass().getName() + ": " + t.getMessage()
                        + (t.getCause() == null ? "" : " cause " + t.getCause().getClass().getName()));
            }
        }
        try {
            note("BadChild.get " + BadChild.get());
        } catch (Throwable t) {
            note("child " + t.getClass().getName() + ": " + t.getMessage());
        }

        note("Ping " + Ping.seen() + " Pong " + Pong.pong);

        note("Slow.read " + Slow.read());
        Slow.other.join();
        note("other saw " + Slow.seen[0] + " " + Slow.seen[1]);
        note("Base.calls " + Base.calls);
        note("Escape.read " + Escape.read());
        Escape.other.join();
        note("escaped instance saw " + Escape.seen);
        note("Base2.ready " + Base2.ready);
        Base2.other.join();
        note("Sub2 user saw " + Base2.seen);

        for (String s : log) System.out.println(s);
    }
}
