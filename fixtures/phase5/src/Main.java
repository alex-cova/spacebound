public class Main {
    static String greeting = "hi";

    static int addAll(int[] xs) {
        int sum = 0;
        for (int i = 0; i < xs.length; i++) {
            sum = sum + xs[i];
        }
        return sum;
    }

    static String join(String[] parts, String sep) {
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < parts.length; i++) {
            if (i > 0) {
                sb.append(sep);
            }
            sb.append(parts[i]);
        }
        return sb.toString();
    }

    public static void main(String[] args) {
        // Strings and concatenation.
        System.out.println(greeting);
        String who = "world";
        System.out.println("hello, " + who + "!");
        System.out.println("1 + 2 = " + (1 + 2));
        System.out.println("null is " + null);
        StringBuilder sb = new StringBuilder();
        sb.append("n=").append(42).append(" ok=").append(true);
        System.out.println(sb.toString());
        System.out.println("abc".length());
        System.out.println("abc".charAt(1));
        System.out.println("abc".concat("def"));
        System.out.println("abc".equals("abc"));
        System.out.println("abc".equals("abd"));

        // Objects, fields, virtual dispatch.
        Point p = new Point(3, 4);
        Point q = new Point(1, 1);
        System.out.println(p.sum());
        System.out.println(q.sum());
        System.out.println(p);
        System.out.println(Point.count());
        Shape s = new Square(5);
        System.out.println(s.describe());
        System.out.println(s.kind());
        System.out.println(s instanceof Square);
        Object sobj = s;
        System.out.println(sobj instanceof Point);
        Square sq = (Square) s;
        System.out.println(sq.area());

        // Arrays.
        int[] xs = new int[5];
        for (int i = 0; i < xs.length; i++) {
            xs[i] = i * i;
        }
        System.out.println(addAll(xs));
        String[] words = new String[2];
        words[0] = "foo";
        words[1] = "bar";
        System.out.println(join(words, "-"));
        Point[] pts = new Point[2];
        pts[0] = p;
        pts[1] = q;
        System.out.println(pts[0].sum() + pts[1].sum());

        // Exceptions: implicit, explicit, finally, rethrow.
        try {
            int one = 1;
            int zero = 0;
            int z = one / zero;
            System.out.println(z);
        } catch (ArithmeticException e) {
            System.out.println("caught: " + e.getMessage());
        }
        try {
            int[] a = null;
            System.out.println(a.length);
        } catch (NullPointerException e) {
            System.out.println("caught NPE");
        }
        try {
            int[] b = new int[2];
            b[5] = 1;
        } catch (ArrayIndexOutOfBoundsException e) {
            System.out.println("caught OOB");
        }
        try {
            Object o = "not a point";
            Point r = (Point) o;
            System.out.println(r);
        } catch (ClassCastException e) {
            System.out.println("caught CCE");
        }
        try {
            Object[] os = new String[1];
            os[0] = new Point(9, 9);
            System.out.println("stored");
        } catch (ArrayStoreException e) {
            System.out.println("caught ASE");
        }
        try {
            throw new IllegalArgumentException("boom " + 7);
        } catch (IllegalArgumentException e) {
            System.out.println("caught: " + e.getMessage());
        }
        try {
            try {
                throw new IllegalStateException("inner");
            } catch (IllegalStateException e) {
                System.out.println("rethrown");
                throw e;
            }
        } catch (IllegalStateException e) {
            System.out.println("caught: " + e.getMessage());
        }
        try {
            System.out.println("try");
        } finally {
            System.out.println("finally");
        }
        System.out.println("done");
    }
}
