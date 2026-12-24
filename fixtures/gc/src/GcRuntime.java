import java.util.Arrays;
import java.util.Comparator;

/** References that only the C runtime holds: sort buffers, splits, causes. */
public class GcRuntime {
    static class Problem extends RuntimeException {
        final String detail;
        Problem(String message, String detail) {
            super(message);
            this.detail = detail;
        }
    }

    static class Item implements Comparable<Item> {
        final String key;
        final int order;
        Item(int order) {
            this.order = order;
            this.key = "k" + (order * 7919 % 1000);
        }
        public int compareTo(Item other) {
            // Allocates, so collections run while the merge buffer is live.
            String a = key + "";
            String b = other.key + "";
            int[] noise = new int[64];
            noise[3] = a.length();
            return a.compareTo(b);
        }
    }

    static RuntimeException chained(int i) {
        RuntimeException root = new IllegalStateException("root" + i);
        RuntimeException top = new Problem("top" + i, "detail" + i);
        top.initCause(root);
        top.addSuppressed(new IllegalArgumentException("sup" + i));
        return top;
    }

    static void churn(int n) {
        for (int i = 0; i < n; i++) {
            byte[] b = new byte[i % 200];
            if (b.length > 1000) {
                System.out.println("impossible");
            }
        }
    }

    public static void main(String[] args) {
        Item[] items = new Item[1200];
        for (int i = 0; i < items.length; i++) {
            items[i] = new Item(i);
        }
        Arrays.sort(items);
        boolean sorted = true;
        for (int i = 1; i < items.length; i++) {
            int c = items[i - 1].key.compareTo(items[i].key);
            sorted &= c < 0 || (c == 0 && items[i - 1].order < items[i].order);
        }
        System.out.println("sorted " + sorted + " " + items[0].key + " " + items[1199].key);

        StringBuilder text = new StringBuilder();
        for (int i = 0; i < 3000; i++) {
            text.append("w").append(i).append(i % 2 == 0 ? "," : "--");
        }
        String[] comma = text.toString().split(",");
        String[] regex = text.toString().split("[,-]+");
        System.out.println("split " + comma.length + " " + comma[700] + " " + regex.length + " " + regex[2999]);

        RuntimeException kept = chained(1);
        for (int i = 0; i < 3000; i++) {
            RuntimeException e = chained(i);
            if (i % 1000 == 0) {
                System.out.println(e.getMessage() + " " + e.getCause().getMessage());
            }
            try {
                throw new Problem("m" + i, "d" + i);
            } catch (Problem p) {
                churn(3);
                if (!p.getMessage().equals("m" + i) || !p.detail.equals("d" + i) || p.getCause() != null
                        || p.getSuppressed().length != 0) {
                    System.out.println("stale exception data at " + i);
                    return;
                }
            }
        }
        System.gc();
        System.out.println(kept.getMessage() + " " + kept.getCause().getMessage() + " "
                + kept.getSuppressed()[0].getMessage() + " " + ((Problem) kept).detail);

        String[] boxes = new String[3];
        for (int i = 0; i < 3; i++) {
            boxes[i] = Integer.valueOf(i).toString() + Long.valueOf(i + 5000000000L) + Boolean.valueOf(i == 1);
        }
        churn(5000);
        System.out.println(boxes[0] + boxes[1] + boxes[2]);

        int[] big = new int[300000];
        for (int round = 0; round < 60; round++) {
            int[] next = new int[300000 + round];
            next[round] = big[Math.max(0, round - 1)] + 1;
            big = next;
        }
        System.out.println("large " + big[59] + " " + big[60]);
    }
}
