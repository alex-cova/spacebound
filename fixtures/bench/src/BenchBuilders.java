/** A StringBuilder and its String per step. */
public final class BenchBuilders {
    public static void main(String[] args) {
        long length = 0;
        for (int i = 0; i < 3_000_000; i++) {
            length += new StringBuilder().append("item-").append(i).toString().length();
        }
        System.out.println(length);
        System.gc();
    }
}
