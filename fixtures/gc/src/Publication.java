// RT-006 litmus test: a writer publishes new objects through plain (racy)
// static fields, and readers use what they see at once. JLS 17.5 guarantees
// that a reader sees the final fields that the constructor wrote, so on the
// JVM every count below is 0. Without a release fence between the
// initializing stores and the publishing store, an arm64 reader can see a
// zero final field or a zero class pointer (a crash in the virtual call).
// Strings and arrays come from runtime producers: their length and text
// must be complete too.
//
// Usage: Publication [rounds] [readers] [all|fields]
// `fields` leaves out the class checks and virtual calls (no crash, only
// counts); either mode also prints how many objects the readers saw.
public class Publication {
    abstract static class Shape {
        abstract int area();
    }

    static final class Box extends Shape {
        final int a;
        final int b;
        final int c;
        final int d;

        Box(int i) {
            a = i;
            b = i;
            c = i;
            d = i;
        }

        @Override
        int area() {
            return a + b + c + d;
        }
    }

    static final class Dot extends Shape {
        final int x;

        Dot(int i) {
            x = i;
        }

        @Override
        int area() {
            return 4 * x;
        }
    }

    // Plain fields on purpose: the race is the test.
    static Shape shape;
    static Dot dot;
    static String text;
    static int[] cells;
    static Integer boxed;
    static volatile boolean done;

    static final class Reader extends Thread {
        final boolean calls;
        long seen;
        long zeroFields;
        long wrongCalls;
        long badStrings;
        long badArrays;
        long badBoxes;

        Reader(boolean calls) {
            this.calls = calls;
        }

        @Override
        public void run() {
            Shape last = null;
            Dot lastDot = null;
            String lastText = null;
            int[] lastCells = null;
            Integer lastBoxed = null;
            while (!done) {
                Dot o = dot;
                if (o != null && o != lastDot) {
                    lastDot = o;
                    seen++;
                    if (o.x == 0) zeroFields++;
                }
                Shape s = calls ? shape : null;
                if (s != null && s != last) {
                    last = s;
                    seen++;
                    int v = s instanceof Box box ? box.a : ((Dot) s).x;
                    if (v == 0) zeroFields++;
                    if (s.area() != 4 * v) wrongCalls++;
                }
                String t = text;
                if (t != null && t != lastText) {
                    lastText = t;
                    if (t.length() < 2 || t.charAt(0) != 'v') badStrings++;
                }
                int[] c = cells;
                if (c != null && c != lastCells) {
                    lastCells = c;
                    if (c.length < 1 || c.length > 8) badArrays++;
                }
                Integer b = boxed;
                if (b != null && b != lastBoxed) {
                    lastBoxed = b;
                    if (b.intValue() < 1000) badBoxes++;
                }
            }
        }
    }

    public static void main(String[] args) throws Exception {
        int rounds = args.length > 0 ? Integer.parseInt(args[0]) : 1_000_000;
        int count = args.length > 1 ? Integer.parseInt(args[1]) : 2;
        boolean verbose = args.length > 2;
        boolean calls = !verbose || !args[2].equals("fields");
        Reader[] readers = new Reader[count];
        for (int i = 0; i < count; i++) {
            readers[i] = new Reader(calls);
            readers[i].start();
        }
        for (int i = 1; i <= rounds; i++) {
            dot = new Dot(i);
            shape = (i & 1) == 0 ? new Box(i) : new Dot(i);
            if ((i & 7) == 0) {
                text = "v" + i;
                cells = new int[1 + ((i >> 3) & 7)];
                boxed = Integer.valueOf(1000 + i);
            }
        }
        done = true;
        long seen = 0, zero = 0, wrong = 0, strings = 0, arrays = 0, boxes = 0;
        for (Reader r : readers) {
            r.join();
            seen += r.seen;
            zero += r.zeroFields;
            wrong += r.wrongCalls;
            strings += r.badStrings;
            arrays += r.badArrays;
            boxes += r.badBoxes;
        }
        System.out.println("rounds " + rounds + ", readers " + count);
        System.out.println("zero final fields " + zero);
        System.out.println("wrong virtual calls " + wrong);
        System.out.println("incomplete strings " + strings);
        System.out.println("bad array lengths " + arrays);
        System.out.println("bad boxes " + boxes);
        if (verbose) System.out.println("objects seen " + seen);
    }
}
