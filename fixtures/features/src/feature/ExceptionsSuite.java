package feature;

/** Handlers, `finally`, multi-catch, try-with-resources, rethrow. */
final class ExceptionsSuite {
    static final class Res implements AutoCloseable {
        final String tag;
        boolean open = true;

        Res(String tag) {
            this.tag = tag;
        }

        @Override
        public void close() {
            open = false;
        }
    }

    static void run() {
        try {
            int z = 1 / 0;
            System.out.println(z);
        } catch (ArithmeticException e) {
            System.out.println("ex:arith " + e.getClass().getSimpleName());
        }

        try {
            try {
                throw new IllegalArgumentException("inner");
            } finally {
                System.out.println("ex:finally-inner");
            }
        } catch (IllegalArgumentException e) {
            System.out.println("ex:re " + e.getMessage());
        }

        try {
            Object o = "x";
            Integer bad = (Integer) o;
            System.out.println(bad);
        } catch (ClassCastException | NullPointerException e) {
            System.out.println("ex:multi " + e.getClass().getSimpleName());
        }

        try (Res r = new Res("r")) {
            System.out.println("ex:try-res " + r.tag);
        }
        System.out.println("ex:closed");
    }
}