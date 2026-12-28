/** Boxes that never leave the loop. */
public final class BenchBoxing {
    public static void main(String[] args) {
        long sum = 0;
        for (int i = 0; i < 30_000_000; i++) {
            Integer a = Integer.valueOf(i);
            Long b = Long.valueOf(a.intValue() + 1000L);
            sum += b.longValue();
        }
        System.out.println(sum);
        System.gc();
    }
}
