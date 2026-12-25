import java.io.UnsupportedEncodingException;

/** StringBuffer, classes that define their own CharSequence or Appendable, and decoding bytes. */
public class CharSequences {
    record Tag(String s) implements CharSequence {
        public int length() {
            return s.length() + 2;
        }

        public char charAt(int i) {
            return i == 0 ? '<' : i == length() - 1 ? '>' : s.charAt(i - 1);
        }

        public CharSequence subSequence(int a, int b) {
            return toString().substring(a, b);
        }

        public String toString() {
            return "<" + s + ">";
        }
    }

    static class Sink implements Appendable {
        int n;

        public Appendable append(CharSequence c) {
            n += c.length();
            return this;
        }

        public Appendable append(CharSequence c, int a, int b) {
            n += b - a;
            return this;
        }

        public Appendable append(char c) {
            n++;
            return this;
        }
    }

    static long seed = 5;

    static int next(int bound) {
        seed = seed * 6364136223846793005L + 1442695040888963407L;
        return (int) (seed >>> 40) % bound;
    }

    static int count(CharSequence c) {
        int n = 0;
        for (int i = 0; i < c.length(); i++) if (c.charAt(i) == 'a') n++;
        return n;
    }

    static void fill(Appendable a) throws Exception {
        a.append("abc").append(new Tag("x")).append('q').append("hello", 1, 3);
    }

    public static void main(String[] args) throws Exception {
        CharSequence[] all = {
            "banana", new StringBuilder("aab"), new StringBuffer("aaa"), new Tag("aa")
        };
        for (CharSequence c : all)
            System.out.println(
                    count(c)
                            + " "
                            + c.length()
                            + " "
                            + c
                            + " "
                            + c.subSequence(1, 3)
                            + " "
                            + c.isEmpty()
                            + " "
                            + c.toString().hashCode());
        StringBuilder b = new StringBuilder();
        fill(b);
        System.out.println(b);
        StringBuffer f = new StringBuffer("x");
        fill(f);
        System.out.println(f + " " + f.length() + " " + f.indexOf("l") + " " + f.reverse());
        Sink s = new Sink();
        fill(s);
        System.out.println(s.n);
        b.append(new Tag("yy"), 1, 3).insert(0, new Tag("z")).append((CharSequence) null).append(f);
        System.out.println(b);
        System.out.println(
                "a<k>".contains(new Tag("k"))
                        + " "
                        + String.join(new Tag("-"), "a", "b")
                        + " "
                        + "<k>".contentEquals(new Tag("k")));
        f.setLength(2);
        f.append(1)
                .append(2L)
                .append(true)
                .append('c')
                .append(1.5)
                .append(new Tag("o"))
                .append((Object) null)
                .insert(1, "!!")
                .deleteCharAt(0);
        System.out.println(f + " " + (f.getClass() == StringBuffer.class) + f.getClass().getName());
        try {
            f.charAt(99);
        } catch (IndexOutOfBoundsException e) {
            System.out.println("range");
        }
        StringBuffer shared = new StringBuffer();
        Thread[] ts = new Thread[4];
        for (int i = 0; i < 4; i++) {
            ts[i] =
                    new Thread(
                            () -> {
                                for (int k = 0; k < 5000; k++) {
                                    shared.append("ab");
                                    try {
                                        shared.charAt(-1);
                                    } catch (IndexOutOfBoundsException e) {
                                    }
                                }
                            });
            ts[i].start();
        }
        for (Thread t : ts) t.join();
        System.out.println(shared.length());
        byte[] raw = {
            104, -61, -87, -1, -30, -126, 65, -19, -96, -128, -16, -97, -104, -128, -16, -97, 65
        };
        for (String cs :
                new String[] {
                    "UTF-8", "ISO-8859-1", "US-ASCII", "UTF-16", "UTF-16LE", "UTF-16BE"
                }) {
            String t = new String(raw, cs);
            System.out.println(cs + t.length() + " " + t.hashCode());
        }
        System.out.println(
                new String(raw, 0, 3).length()
                        + new String()
                        + new String("k")
                        + (new String("k") == "k")
                        + new String(b).length()
                        + new String(f));
        try {
            new String(raw, 5, 99);
        } catch (StringIndexOutOfBoundsException e) {
            System.out.println(e.getMessage());
        }
        try {
            new String(raw, "zz");
        } catch (UnsupportedEncodingException e) {
            System.out.println(e.getMessage());
        }
        long h = 0;
        for (int i = 0; i < 20000; i++) {
            byte[] x = new byte[next(9)];
            for (int k = 0; k < x.length; k++) {
                int q = next(6);
                x[k] =
                        (byte)
                                (q == 0
                                        ? next(128)
                                        : q == 1
                                                ? 0xE0 + next(16)
                                                : q == 2
                                                        ? 0xF0 + next(8)
                                                        : q == 3 ? 0xED : 0x80 + next(64));
            }
            for (String cs : new String[] {"UTF-8", "UTF-16", "UTF-16LE"}) {
                String t = new String(x, cs);
                h = h * 31 + t.hashCode();
            }
            if (i % 4000 == 0) System.out.println(h);
        }
        System.out.println(h);
    }
}
