import java.util.ArrayList;
import java.util.List;

/** Builders that live through collections: old ones that get a new buffer, and many that die. */
public class GcBuilders {
    static String part(int i) {
        return new StringBuilder().append("<").append(i).append('|').append(i * 0.5).append(i % 3 == 0 ? "é" : "e").append(">").toString();
    }

    static int garbage(int rounds) {
        int length = 0;
        for (int i = 0; i < rounds; i++) {
            length += part(i).length();
        }
        return length;
    }

    static long hash(CharSequence text) {
        long h = 0;
        for (int i = 0; i < text.length(); i++) {
            h = h * 31 + text.charAt(i);
        }
        return h;
    }

    public static void main(String[] args) throws Exception {
        List<StringBuilder> kept = new ArrayList<>();
        for (int i = 0; i < 40; i++) {
            kept.add(i % 2 == 0 ? new StringBuilder() : new StringBuilder(i * 10));
        }
        int dropped = 0;
        for (int round = 0; round < 60; round++) {
            for (int i = 0; i < kept.size(); i++) {
                kept.get(i).append(part(round * i));
            }
            dropped += garbage(400);
            if (round % 20 == 19) {
                System.gc();
            }
        }
        long all = 0;
        for (StringBuilder one : kept) {
            all = all * 17 + hash(one);
        }
        System.out.println(all + " " + dropped);

        StringBuilder self = new StringBuilder("ab");
        for (int i = 0; i < 12; i++) {
            self.append(self);
        }
        System.out.println(self.length() + " " + hash(self));

        StringBuilder empty = new StringBuilder(0);
        System.out.println(empty.length() + " [" + empty + "] " + empty.append("").append('x').insert(0, "é").reverse());
        StringBuilder wide = new StringBuilder(5_000_000);
        System.out.println(wide.capacity() + " " + wide.append("text").length() + " " + wide.capacity());
        wide.ensureCapacity(20_000_000);
        System.out.println(wide.append(1L).append(true).append((Object) null) + " " + (wide.capacity() >= 20_000_000));
        wide.setLength(3);
        wide.setLength(5);
        System.out.println(hash(wide) + " " + new StringBuilder("\ud83d").append('\ude00').codePointAt(0));

        long[] found = new long[3];
        Thread[] threads = new Thread[found.length];
        for (int t = 0; t < threads.length; t++) {
            int id = t;
            threads[t] = new Thread(() -> {
                StringBuilder mine = new StringBuilder();
                for (int i = 0; i < 300; i++) {
                    mine.append(part(i + id));
                    garbage(20);
                }
                found[id] = hash(mine);
            });
            threads[t].start();
        }
        for (Thread thread : threads) {
            thread.join();
        }
        System.out.println(found[0] + " " + found[1] + " " + found[2]);
    }
}
