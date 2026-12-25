import java.io.BufferedWriter;
import java.io.IOException;
import java.io.OutputStream;
import java.io.OutputStreamWriter;
import java.io.PrintStream;
import java.io.PrintWriter;

/** System.out and System.err used as other streams. */
public class StandardStreams {
    static final PrintWriter ERRORS = new PrintWriter(System.err, true);

    static void greet(OutputStream out, String name) throws IOException {
        out.write(("hello " + name + "\n").getBytes());
        out.flush();
    }

    static void both(PrintStream out) throws IOException {
        greet(out, "parameter");
    }

    public static void main(String[] args) throws IOException {
        System.out.println("first");
        BufferedWriter writer = new BufferedWriter(new OutputStreamWriter(System.out));
        writer.write("writer\n");
        writer.flush();
        System.out.println("between");
        greet(System.out, "out");
        greet(System.err, "err");
        both(System.err);
        OutputStream stream = System.out;
        stream.write('x');
        stream.write('\n');
        stream.flush();
        ERRORS.println("problem");
        ERRORS.printf("%d of %d%n", 1, 2);
        new IllegalStateException("trace").printStackTrace(ERRORS);
        System.out.println("last");
    }
}
