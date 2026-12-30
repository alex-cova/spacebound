// Loops for the vectorizer check of RT-006 (and RT-009): an int[] sum, whose
// accesses stay plain, and an Object[] count, whose element loads became
// `unordered`. bench/rt006.sh compiles the captured IR with
// -Rpass=loop-vectorize -Rpass-missed=loop-vectorize.
public class SumLoop {
    static int sum(int[] a) {
        int s = 0;
        for (int i = 0; i < a.length; i++) {
            s += a[i];
        }
        return s;
    }

    static int present(Object[] a) {
        int n = 0;
        for (int i = 0; i < a.length; i++) {
            if (a[i] != null) n++;
        }
        return n;
    }

    public static void main(String[] args) {
        int[] values = new int[1000];
        Object[] objects = new Object[1000];
        for (int i = 0; i < values.length; i++) {
            values[i] = i;
            if (i % 3 == 0) objects[i] = values;
        }
        System.out.println(sum(values) + " " + present(objects));
    }
}
