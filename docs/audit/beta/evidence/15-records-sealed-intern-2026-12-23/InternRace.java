public class InternRace {
    static final int THREADS = 8;
    static final int ITERS = 2000;
    static final String[] canonical = new String[THREADS];
    static final int[] errors = new int[THREADS];
    static String freshKey(int i) {
        String w = "padkey" + (i % 50) + "pad";
        return w.substring(3, w.length() - 3);
    }
    public static void main(String[] args) throws Exception {
        Thread[] ts = new Thread[THREADS];
        for (int t = 0; t < THREADS; t++) {
            final int id = t;
            ts[t] = new Thread(() -> {
                String mine = null;
                for (int i = 0; i < ITERS; i++) {
                    String fresh = freshKey(i);
                    String q = fresh.intern();
                    if (!q.equals(fresh)) errors[id]++;
                    if (i % 50 == 7 && mine == null) mine = q;
                }
                canonical[id] = mine;
            });
        }
        for (Thread t : ts) t.start();
        for (Thread t : ts) t.join();
        int bad = 0;
        String ref = "key7".intern();
        for (int t = 0; t < THREADS; t++) {
            bad += errors[t];
            if (canonical[t] != ref) bad++;
        }
        String prefix = "l";
        String dyn = prefix + "it";
        System.out.println("mismatch=" + bad);
        System.out.println("literal=" + ("lit" == dyn.intern()));
    }
}
