// String access cost. Usage: StringOps <reps>
// charAt over a 1000-unit ASCII string, over a 1000-unit string that is half
// 'é' (two UTF-8 bytes each), and over a 100k-unit non-ASCII string read
// backwards (beyond the per-thread position cache); length() in a loop; and
// StringBuilder.append(char).
public class StringOps {
    static String make(int n, boolean ascii) {
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < n; i++) sb.append(ascii || (i & 1) == 0 ? (char) ('a' + i % 26) : '\u00e9');
        return sb.toString();
    }

    static long scan(String s, int reps) {
        long sum = 0;
        int len = s.length();
        for (int r = 0; r < reps; r++)
            for (int i = 0; i < len; i++) sum += s.charAt(i);
        return sum;
    }

    static long scanBack(String s, int reps) {
        long sum = 0;
        int len = s.length();
        for (int r = 0; r < reps; r++)
            for (int i = len - 1; i >= 0; i -= 97) sum += s.charAt(i);
        return sum;
    }

    public static void main(String[] args) {
        int reps = args.length > 0 ? Integer.parseInt(args[0]) : 20_000;
        String ascii = make(1000, true);
        String latin = make(1000, false);
        String big = make(100_000, false);

        long t0 = System.nanoTime();
        long a = scan(ascii, reps);
        long t1 = System.nanoTime();
        System.out.println("case=charAt_ascii ns_per_char=" + String.format("%.3f", (t1 - t0) / (1000.0 * reps)) + " checksum=" + a);

        t0 = System.nanoTime();
        long b = scan(latin, reps);
        t1 = System.nanoTime();
        System.out.println("case=charAt_nonascii ns_per_char=" + String.format("%.3f", (t1 - t0) / (1000.0 * reps)) + " checksum=" + b);

        int backReps = Math.max(1, reps / 20);
        t0 = System.nanoTime();
        long c = scanBack(big, backReps);
        t1 = System.nanoTime();
        System.out.println("case=charAt_nonascii_100k_stride97_backwards ns_per_char="
                + String.format("%.3f", (t1 - t0) / ((100_000.0 / 97) * backReps)) + " checksum=" + c);

        t0 = System.nanoTime();
        long d = 0;
        for (int r = 0; r < reps * 1000; r++) d += latin.length();
        t1 = System.nanoTime();
        System.out.println("case=length_nonascii ns_per_call=" + String.format("%.3f", (t1 - t0) / (1000.0 * reps)) + " checksum=" + d);

        t0 = System.nanoTime();
        StringBuilder sb = new StringBuilder();
        long e = 0;
        for (int r = 0; r < reps; r++) {
            sb.setLength(0);
            for (int i = 0; i < 1000; i++) sb.append((char) ('a' + (i & 15)));
            e += sb.length();
        }
        t1 = System.nanoTime();
        System.out.println("case=sb_append_char ns_per_char=" + String.format("%.3f", (t1 - t0) / (1000.0 * reps)) + " checksum=" + e);
    }
}
