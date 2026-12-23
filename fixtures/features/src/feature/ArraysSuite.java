package feature;

/** 1-D primitive and reference arrays, `clone`, foreach, varargs. */
final class ArraysSuite {
    static void run() {
        int[] xs = new int[3];
        for (int i = 0; i < xs.length; i++) {
            xs[i] = i + 1;
        }
        System.out.println("arr:prim " + xs[2]);
        String[] ss = {"a", "b"};
        System.out.println("arr:ref " + join(ss));
        int[] cloned = xs.clone();
        System.out.println("arr:clone " + (cloned[0] + cloned.length));
        int sum = 0;
        for (int v : xs) {
            sum += v;
        }
        System.out.println("arr:for " + sum);
        System.out.println("arr:var " + spread("x", "y", "z"));
        Point[] pts = new Point[2];
        pts[0] = new Point(1, 2);
        pts[1] = new Point(3, 4);
        System.out.println("arr:obj " + (pts[0].x + pts[1].y));
    }

    static String join(String[] parts) {
        return parts[0] + parts[1];
    }

    @SafeVarargs
    static String spread(String... values) {
        return values[0] + values.length;
    }

    static final class Point {
        final int x;
        final int y;

        Point(int x, int y) {
            this.x = x;
            this.y = y;
        }
    }
}