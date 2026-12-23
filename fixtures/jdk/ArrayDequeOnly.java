import java.util.ArrayDeque;

/// Explicit-admit JVM parity: `--admit java/util/ArrayDeque` plus its
/// iterator compiles deque core operations and iteration.
public class ArrayDequeOnly {
    public static void main(String[] args) {
        ArrayDeque<String> d = new ArrayDeque<String>();
        d.addFirst("b");
        d.addLast("c");
        d.offerFirst("a");
        d.offerLast("d");
        System.out.println("size=" + d.size());
        System.out.println("peek=" + d.peekFirst() + "," + d.peekLast());
        System.out.println("poll=" + d.pollFirst() + "," + d.pollLast());
        System.out.println("rest=" + d);
        for (String s : d) {
            System.out.println("it=" + s);
        }
        System.out.println("empty=" + new ArrayDeque<String>().isEmpty());
    }
}
