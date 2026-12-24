/**
 * Array loops that allocate on every step. An optimizer can keep only a
 * pointer into the array, which must still keep the array alive.
 */
public class GcArrays {
    static Object sink;

    static int[] make(int n, int step) {
        int[] a = new int[n];
        for (int i = 0; i < n; i++) {
            a[i] = i * step;
        }
        return a;
    }

    static long forward(int n, int step) {
        int[] a = make(n, step);
        long total = 0;
        for (int i = 0; i < n; i++) {
            sink = new int[8];
            total += a[i];
        }
        return total;
    }

    static long backward(int n, int step) {
        int[] a = make(n, step);
        long total = 0;
        for (int i = n - 1; i >= 0; i--) {
            sink = new int[8];
            total += a[i];
        }
        return total;
    }

    static long shifted(int n, int step) {
        int[] a = make(n, step);
        long total = 0;
        for (int i = 500; i < n + 500; i++) {
            sink = new Object[3];
            total += a[i - 500];
        }
        return total;
    }

    static long nested(int n) {
        int[][] rows = new int[n][];
        for (int i = 0; i < n; i++) {
            rows[i] = make(n, i);
        }
        long total = 0;
        for (int j = 0; j < n; j++) {
            for (int i = 0; i < n; i++) {
                sink = new int[2];
                total += rows[i][j];
            }
        }
        return total;
    }

    static int strings(int n) {
        String[] a = new String[n];
        for (int i = 0; i < n; i++) {
            a[i] = "s" + i;
        }
        StringBuilder all = new StringBuilder();
        for (int i = 0; i < n; i++) {
            all.append(a[i]);
        }
        return all.toString().hashCode();
    }

    public static void main(String[] args) {
        for (int step = 1; step < 4; step++) {
            System.out.println(forward(1000, step) + " " + backward(1000, step) + " " + shifted(1000, step)
                + " " + nested(40) + " " + strings(200));
        }
    }
}
