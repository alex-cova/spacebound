package feature;

/** `<clinit>` and instance initializers (`<init>` bytecode). */
final class ClinitSuite {
    static final int TICK;

    static {
        TICK = 11;
    }

    final int bump;

    {
        bump = 1;
    }

    static void run() {
        touch();
        System.out.println("clinit " + TICK + (new ClinitSuite().bump));
    }

    private static void touch() {
        // Referencing the class runs `<clinit>` once.
        if (TICK < 0) {
            System.out.println("clinit:unreachable");
        }
    }
}