import java.io.ByteArrayOutputStream;
import java.io.PrintStream;
import java.nio.charset.StandardCharsets;
import java.util.List;

/** Programs can put other streams in place of System.out and System.err. */
public class SystemStreams {
    private static String during(Runnable task) {
        PrintStream out = System.out;
        PrintStream err = System.err;
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        PrintStream both = new PrintStream(bytes, true, StandardCharsets.UTF_8);
        System.setOut(both);
        System.setErr(both);
        try {
            task.run();
        } finally {
            System.setOut(out);
            System.setErr(err);
        }
        return bytes.toString(StandardCharsets.UTF_8);
    }

    /** The method has room for one value only. */
    static class Refused extends IllegalStateException {
        Refused() {
            super("refused");
            setStackTrace(new StackTraceElement[0]);
        }

        @Override
        public void printStackTrace() {
            super.printStackTrace();
        }
    }

    public static void main(String[] args) {
        PrintStream before = System.out;
        String text = during(() -> {
            System.out.println("text");
            System.out.print(5);
            System.out.print('c');
            System.out.println(2.5);
            System.out.printf("%s-%d%n", "\u00e9", 7);
            System.err.println((Object) null);
            List.of("a", "b").forEach(System.out::println);
            StackTraceElement[] none = {};
            IllegalStateException failure = new IllegalStateException("failure");
            failure.setStackTrace(none);
            failure.printStackTrace();
            new Refused().printStackTrace();
            System.out.append("end").append('.').flush();
        });
        System.out.print(text.replace("\n", "|\n"));
        System.out.println();
        System.out.println(System.out == before);
        System.setErr(null);
        try {
            System.err.println("nothing");
        } catch (NullPointerException e) {
            System.out.println("no stream");
        }
    }
}
