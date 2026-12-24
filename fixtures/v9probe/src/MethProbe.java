import java.io.IOException;
import java.lang.reflect.Method;

/** v9 `Method` rows: equals, hashCode, toString, isAccessible. */
public class MethProbe {
    public interface WithDefault {
        default void run() {}

        void plain();
    }

    public static class Target {
        public static int add(int a, int b) {
            return a + b;
        }

        protected final String mix(int[] a, double[][] b, String c) {
            return c;
        }

        private void risky(Object o) throws IOException, InterruptedException {}
    }

    public static class Other {
        public static int add(int a, int b) {
            return a - b;
        }
    }

    @SuppressWarnings("deprecation")
    public static void main(String[] args) throws Exception {
        Method add = Target.class.getDeclaredMethod("add", int.class, int.class);
        Method again = Target.class.getDeclaredMethod("add", int.class, int.class);
        Method mix = Target.class.getDeclaredMethod("mix", int[].class, double[][].class, String.class);
        Method risky = Target.class.getDeclaredMethod("risky", Object.class);
        Method other = Other.class.getDeclaredMethod("add", int.class, int.class);

        System.out.println("eq=" + add.equals(again) + "," + add.equals(mix) + ","
            + add.equals(other) + "," + add.equals(null));
        System.out.println("hash=" + (add.hashCode() == again.hashCode()));
        System.out.println(add.toString());
        System.out.println(mix.toString());
        System.out.println(risky.toString());
        System.out.println("isAcc=" + risky.isAccessible());
        risky.setAccessible(true);
        System.out.println("isAcc=" + risky.isAccessible());
    }
}
