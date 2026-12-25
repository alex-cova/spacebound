import java.io.BufferedReader;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.Closeable;
import java.io.FilterInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.io.OutputStreamWriter;
import java.io.PrintWriter;
import java.io.StringReader;
import java.io.StringWriter;
import java.io.Writer;
import java.nio.charset.Charset;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.Properties;
import java.util.TreeMap;

/** Streams, readers and writers in memory, and close() through every type that declares it. */
public class ByteStreams {
    static class Loud extends FilterInputStream {
        Loud(InputStream i) {
            super(i);
        }

        @Override
        public void close() throws IOException {
            System.out.println("closed");
            super.close();
        }
    }

    static class Resource implements Closeable {
        @Override
        public void close() {
            System.out.println("resource");
        }
    }

    static class Count extends OutputStream {
        int sum;

        @Override
        public void write(int b) {
            sum += b;
        }

        @Override
        public void close() {
            System.out.println("count " + sum);
        }
    }

    public static void main(String[] a) throws Exception {
        Closeable closeable = new Resource();
        closeable.close();
        AutoCloseable auto = new Resource();
        auto.close();
        OutputStream count = new Count();
        count.write(5);
        count.close();
        try (AutoCloseable r = new Resource()) {
            System.out.println("in");
        }
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        out.write(65);
        out.write(new byte[] {66, 67, -1});
        System.out.println(out.size() + " " + Arrays.toString(out.toByteArray()));
        try (InputStream in = new Loud(new ByteArrayInputStream(out.toByteArray()))) {
            System.out.println(
                    in.read()
                            + " "
                            + in.available()
                            + " "
                            + Arrays.toString(in.readAllBytes())
                            + " "
                            + in.read());
        }
        Writer w = new OutputStreamWriter(out, StandardCharsets.UTF_8);
        w.write("h\u00e9 \u20ac \ud83d\ude00\n");
        w.flush();
        System.out.println(Arrays.toString(out.toByteArray()));
        BufferedReader br =
                new BufferedReader(
                        new InputStreamReader(
                                new ByteArrayInputStream(
                                        "l1 \u00e9\r\nl2\n\nend".getBytes(StandardCharsets.UTF_8)),
                                StandardCharsets.UTF_8));
        for (String s; (s = br.readLine()) != null; ) System.out.println("[" + s + "]");
        Properties p = new Properties();
        p.load(
                new ByteArrayInputStream(
                        "# c\na = 1\nb.c: two\\\n  more\nk\\u0041=\\u00e9\n"
                                .getBytes(StandardCharsets.ISO_8859_1)));
        System.out.println(new TreeMap<>(p));
        p.load(new StringReader("x=y"));
        StringWriter sw = new StringWriter();
        PrintWriter pw = new PrintWriter(sw);
        pw.println("hi " + 3);
        pw.printf("%05d", 42);
        pw.flush();
        System.out.println(sw);
        System.out.println(
                p.getProperty("x") + Charset.forName("utf-8") + Charset.isSupported("nope"));
    }
}
