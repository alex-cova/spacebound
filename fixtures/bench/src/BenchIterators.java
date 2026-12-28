import java.util.ArrayList;
import java.util.List;

/** A short-lived iterator per pass over a small list. */
public final class BenchIterators {
    public static void main(String[] args) {
        List<Integer> list = new ArrayList<>();
        for (int i = 0; i < 16; i++) list.add(i);
        long sum = 0;
        for (int pass = 0; pass < 2_000_000; pass++) {
            for (int value : list) sum += value;
        }
        System.out.println(sum);
        System.gc();
    }
}
