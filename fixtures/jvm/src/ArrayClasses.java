import java.util.concurrent.CyclicBarrier;

/** Threads that make the first array of a type at the same time must agree on its class. */
public class ArrayClasses {
    static class A {} static class B {} static class C {} static class D {} static class E {} static class F {} static class G {} static class H {}

    static Object make(int type, int dimensions) {
        return switch (type * 4 + dimensions) {
            case 0 -> new A[1]; case 1 -> new A[1][1]; case 2 -> new A[1][1][1]; case 3 -> new A[1][1][1][1];
            case 4 -> new B[1]; case 5 -> new B[1][1]; case 6 -> new B[1][1][1]; case 7 -> new B[1][1][1][1];
            case 8 -> new C[1]; case 9 -> new C[1][1]; case 10 -> new C[1][1][1]; case 11 -> new C[1][1][1][1];
            case 12 -> new D[1]; case 13 -> new D[1][1]; case 14 -> new D[1][1][1]; case 15 -> new D[1][1][1][1];
            case 16 -> new E[1]; case 17 -> new E[1][1]; case 18 -> new E[1][1][1]; case 19 -> new E[1][1][1][1];
            case 20 -> new F[1]; case 21 -> new F[1][1]; case 22 -> new F[1][1][1]; case 23 -> new F[1][1][1][1];
            case 24 -> new G[1]; case 25 -> new G[1][1]; case 26 -> new G[1][1][1]; case 27 -> new G[1][1][1][1];
            case 28 -> new H[1]; case 29 -> new H[1][1]; case 30 -> new H[1][1][1]; default -> new H[1][1][1][1];
        };
    }

    /** Arrays of another depth, or of other numbers, meet in one variable. */
    static String joined(Object[][] deep, int[][] ints, long[][] longs, Integer[] few, int way) {
        Object[] shallow = deep;
        if (way == 1) {
            shallow = deep[0];
        }
        Object[] rows = way == 0 ? ints : longs;
        Object[] mixed = way == 0 ? ints : few;
        Object any = way == 0 ? ints[0] : longs;
        Cloneable[] copies = way == 0 ? new int[2][3] : new String[4][1][1];
        return shallow[0] + " " + shallow.length + " " + rows[0].getClass().getName() + " " + mixed[1] + " "
                + any.getClass().getName() + " " + copies.length + copies[0].getClass().getName();
    }

    public static void main(String[] args) throws Exception {
        int threads = 4;
        Class<?>[][] seen = new Class<?>[32][threads];
        CyclicBarrier start = new CyclicBarrier(threads);
        Thread[] all = new Thread[threads];
        for (int t = 0; t < threads; t++) {
            int id = t;
            all[t] = new Thread(() -> {
                try {
                    for (int i = 0; i < 32; i++) {
                        start.await();
                        seen[i][id] = make(i / 4, i % 4).getClass();
                    }
                } catch (Exception e) {
                    System.out.println(e);
                }
            });
            all[t].start();
        }
        for (Thread t : all) t.join();
        int different = 0;
        for (Class<?>[] row : seen) for (Class<?> c : row) if (c != row[0]) different++;
        System.out.println("different classes: " + different);
        System.out.println(seen[7][1].getName() + " " + (seen[0][0] == A[].class) + (seen[7][3] == B[][][][].class));
        long sum = 0;
        for (int i = 0; i < 2_000_000; i++) sum += new int[i & 3].length + new Object[2].length;
        System.out.println(sum);
        String[][] deep = {{"a", "b"}, {"c"}};
        System.out.println(joined(new Object[][] {{"x"}, deep}, new int[][] {{1}, null}, new long[1][1], new Integer[] {1, 2}, 1));
        System.out.println(joined(new Object[][] {null, deep}, new int[][] {{1}, null}, new long[1][1], null, 0));
    }
}
