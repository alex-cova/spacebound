import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/** Would make about 300 MB of garbage if its short-lived objects were in the heap. */
public class NoGarbage {
    record Vec(double x, double y) {
        Vec plus(Vec o) { return new Vec(x + o.x, y + o.y); }
        Vec times(double k) { return new Vec(x * k, y * k); }
    }

    record Key(int id, String name) { }

    static int sum(List<Integer> list) {
        int sum = 0;
        for (int n : list) sum += n;
        return sum;
    }

    public static void main(String[] args) {
        Map<Key, Integer> numbers = new HashMap<>();
        for (int i = 0; i < 100; i++) numbers.put(new Key(i, "k"), i);
        List<Integer> list = new ArrayList<>(List.of(1, 2, 3));
        Vec at = new Vec(0, 0);
        long total = 0;
        for (int i = 0; i < 2_000_000; i++) {
            at = at.plus(new Vec(i, 1).times(0.5));
            total += numbers.get(new Key(i % 100, "k")) + sum(list);
        }
        System.out.println(at.x() + " " + at.y() + " " + total);
    }
}
