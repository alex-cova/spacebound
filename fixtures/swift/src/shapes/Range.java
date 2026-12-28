package shapes;

import java.util.Iterator;

/** Can be iterated, and is no collection. */
public class Range implements Iterable<Integer> {
    private final int from, to;

    public Range(int from, int to) { this.from = from; this.to = to; }

    @Override public Iterator<Integer> iterator() {
        return new Iterator<>() {
            private int at = from;

            @Override public boolean hasNext() { return at < to; }

            @Override public Integer next() { return at++; }
        };
    }
}
