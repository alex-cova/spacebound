public class Exceptions {
    public static void main(String[] args) {
        System.out.println("tcf=" + tcf(false));
        System.out.println("tcfThrow=" + tcf(true));
        try {
            String s = null;
            System.out.println(s.length());
        } catch (NullPointerException e) {
            System.out.println("npe=" + e.getClass().getName() + " msg=" + e.getMessage());
        }
        try {
            int[] a = new int[1];
            System.out.println(a[2]);
        } catch (ArrayIndexOutOfBoundsException e) {
            System.out.println("aioobe=" + e.getMessage());
        }
        try (Res r = new Res("r1")) {
            System.out.println("in-twr");
        }
        try (Res r = new Res("r2")) {
            throw new RuntimeException("twr-body");
        } catch (RuntimeException e) {
            System.out.println("twr-catch=" + e.getMessage() + " suppressed=" + e.getSuppressed().length);
        }
        throw new RuntimeException("uncaught-main");
    }

    static String tcf(boolean fail) {
        StringBuilder sb = new StringBuilder();
        try {
            sb.append("t");
            if (fail) throw new IllegalStateException("x");
            sb.append("ok");
        } catch (IllegalStateException e) {
            sb.append("c");
        } finally {
            sb.append("f");
        }
        return sb.toString();
    }

    static class Res implements AutoCloseable {
        final String name;
        Res(String name) { this.name = name; }
        public void close() {
            System.out.println("close " + name);
        }
    }
}
