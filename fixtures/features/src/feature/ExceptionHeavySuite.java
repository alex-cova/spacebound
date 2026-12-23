package feature;

/** Deep try / catch / finally chains and exception dispatch. */
final class ExceptionHeavySuite {
    static void run() {
        System.out.println("exh:a " + levelA(0));
        System.out.println("exh:b " + levelB(1));
        System.out.println("exh:c " + withFinally());
        System.out.println("exh:d " + switchOnType(new IndexOutOfBoundsException("x")));
    }

    static int levelA(int mode) {
        try {
            if (mode == 0) {
                throw new IllegalStateException("a");
            }
            return 1;
        } catch (IllegalStateException e) {
            try {
                throw new IllegalArgumentException(e.getMessage() + "-b");
            } catch (IllegalArgumentException e2) {
                return e2.getMessage().length();
            }
        } finally {
            // empty finally still emits handler tables
        }
    }

    static int levelB(int n) {
        int acc = 0;
        try {
            acc += 10;
            if (n > 0) {
                throw new NumberFormatException("n");
            }
        } catch (NumberFormatException e) {
            acc += 20;
        } catch (RuntimeException e) {
            acc += 30;
        } finally {
            acc += 1;
        }
        return acc;
    }

    static int withFinally() {
        int v = 0;
        try {
            try {
                v = 5 / 0;
            } catch (ArithmeticException e) {
                v = 7;
            } finally {
                v += 1;
            }
            return v;
        } finally {
            v += 10;
        }
    }

    static int switchOnType(Throwable t) {
        return switch (t) {
            case NullPointerException e -> 1;
            case IllegalStateException e -> 2;
            case IndexOutOfBoundsException e -> e.getMessage().length();
            case RuntimeException e -> 9;
            default -> 0;
        };
    }
}