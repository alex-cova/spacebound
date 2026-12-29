public class HeapLimit {
    static final class Node {
        Node next;
        byte[] payload = new byte[1024];

        Node(Node next) {
            this.next = next;
        }
    }

    static void fill() {
        Node keep = null;
        while (true) {
            keep = new Node(keep);
        }
    }

    public static void main(String[] args) {
        try {
            fill();
            System.out.println("unexpectedly finished");
        } catch (OutOfMemoryError e) {
            System.out.println("caught " + e.getClass().getName() + " " + e.getMessage());
        }
        System.gc();
        int[] small = new int[16];
        Runtime runtime = Runtime.getRuntime();
        long max = runtime.maxMemory();
        System.out.println("limits " + (max > 0 && max <= 16L * 1024 * 1024)
                + " " + (runtime.totalMemory() <= max));
        System.out.println("small " + small.length);
    }
}
