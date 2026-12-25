import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.io.PrintStream;
import java.util.Arrays;
import java.util.List;
import java.util.function.Consumer;

/** Streams that the program makes, next to `System.out`. */
public class PrintStreams {
    static class Marked extends PrintStream {
        Marked(OutputStream out) {
            super(out, true);
        }

        @Override
        public void println(String text) {
            super.println("> " + text);
        }
    }

    static void fill(PrintStream out) {
        out.println("e " + 1);
        out.print(2.5);
        out.println('c');
        out.println(new char[] {'x', 'y'});
        out.println((Object) null);
        out.print((String) null);
        out.println(3L);
        out.println(true);
        out.println(1.5f);
        out.print(List.of(1, 2));
        out.println();
        out.printf("%05d-%s%n", 42, "z");
        out.format("%x%n", 255);
        out.append("app").append('c').append("0123", 1, 3);
        out.write('w');
        out.write('\n');
        out.flush();
        System.out.println(out.checkError());
    }

    public static void main(String[] args) throws IOException {
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        try (PrintStream own = new PrintStream(bytes, true, "UTF-8")) {
            fill(own);
            StackTraces.fail(own);
        }
        System.out.print(bytes.toString("UTF-8"));
        bytes.reset();
        new PrintStream(bytes, true, "UTF-8").print("\u00e9\u20ac");
        new PrintStream(bytes, true, "ISO-8859-1").print("\u00e9\u20ac");
        System.out.println(Arrays.toString(bytes.toByteArray()));
        fill(System.out);
        StackTraces.fail(System.out);

        for (PrintStream each : new PrintStream[] {System.out, new PrintStream(System.out), new Marked(System.out)}) {
            each.println("each");
        }
        Object object = System.out;
        ((PrintStream) object).println(object instanceof PrintStream);
        List.of("m", "n").forEach(new Marked(System.out)::println);
        Consumer<Object> printer = new PrintStream(System.out, true)::println;
        printer.accept(7);
        System.err.printf("%s%n", "error");

        PrintStream broken = new PrintStream(new OutputStream() {
            @Override
            public void write(int b) throws IOException {
                throw new IOException("full");
            }
        });
        broken.print("lost");
        System.out.println(broken.checkError());
    }

    static class StackTraces {
        static void fail(PrintStream out) {
            new IllegalStateException("trace").printStackTrace(out);
        }
    }
}
