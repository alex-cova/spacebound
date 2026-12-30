// Heap bytes per String, as HeaderSize measures objects: the change of
// Runtime.totalMemory() - freeMemory() across System.gc() while N distinct
// Strings of one shape are kept in an array. Usage: StringMem <N>
// Shapes: 8 and 64 units of ASCII, of Latin-1 (half U+00E9), of CJK (U+4E00..),
// and an 8-unit text with one supplementary character.
public class StringMem {
    static long used() {
        Runtime rt = Runtime.getRuntime();
        System.gc();
        System.gc();
        return rt.totalMemory() - rt.freeMemory();
    }

    static String make(int shape, int i) {
        StringBuilder b = new StringBuilder();
        int n = shape % 2 == 0 ? 8 : 64;
        String tag = Integer.toString(i, 36);
        for (int k = 0; b.length() < n; k++) {
            if (k < tag.length()) {
                b.append(tag.charAt(k));
            } else if (shape < 2) {
                b.append((char) ('a' + k % 26));
            } else if (shape < 4) {
                b.append(k % 2 == 0 ? '\u00e9' : 'x');
            } else if (shape < 6) {
                b.append((char) (0x4e00 + k));
            } else {
                b.appendCodePoint(0x1f600);
            }
        }
        b.setLength(n);
        return b.toString();
    }

    static final String[] NAMES = {"ascii8", "ascii64", "latin8", "latin64", "cjk8", "cjk64", "supp8"};

    public static void main(String[] args) {
        int n = args.length > 0 ? Integer.parseInt(args[0]) : 1_000_000;
        for (int shape = 0; shape < NAMES.length; shape++) {
            String[] keep = new String[n];
            long before = used();
            for (int i = 0; i < n; i++) {
                keep[i] = make(shape, i);
            }
            long after = used();
            long check = 0;
            for (String s : keep) {
                check += s.length();
            }
            System.out.println("shape=" + NAMES[shape] + " bytes_per_string="
                + String.format("%.1f", (after - before) / (double) n) + " checksum=" + check);
            keep = null;
        }
    }
}
