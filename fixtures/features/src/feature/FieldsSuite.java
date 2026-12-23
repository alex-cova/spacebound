package feature;

/** `final` (static/instance), `volatile`, and field access patterns. */
final class FieldsSuite {
    static final int STATIC_FINAL = 100;
    static volatile long tick;

    final int id;
    final String name;
    volatile int generation;

    private static final LockedCounter COUNTER = new LockedCounter();

    FieldsSuite(int id, String name) {
        this.id = id;
        this.name = name;
        this.generation = 0;
    }

    static final class LockedCounter {
        final int base;
        volatile int count;

        LockedCounter() {
            base = 3;
            count = 0;
        }

        synchronized void bump() {
            count++;
            tick = count;
        }
    }

    static void run() {
        FieldsSuite a = new FieldsSuite(1, "alpha");
        FieldsSuite b = new FieldsSuite(2, "beta");
        System.out.println("field:final-s " + STATIC_FINAL);
        System.out.println("field:final-i " + (a.id + b.name.length()));
        a.generation = 1;
        b.generation = 2;
        System.out.println("field:vol " + (a.generation + b.generation));
        COUNTER.bump();
        COUNTER.bump();
        System.out.println("field:vol-sync " + (COUNTER.count + COUNTER.base + tick));
        System.out.println("field:ref " + (a.name == b.name ? 0 : 1));
    }
}