import java.io.*;
import java.nio.charset.StandardCharsets;

public class OpenStreams {
    static byte[] bytes(String text) { return text.getBytes(StandardCharsets.UTF_8); }

    public static void main(String[] args) throws Exception {
        StreamTokenizer tokens = new StreamTokenizer(new StringReader("x = 3.5 * (y + 'text') // rest\nz"));
        tokens.slashSlashComments(true);
        StringBuilder kinds = new StringBuilder();
        while (tokens.nextToken() != StreamTokenizer.TT_EOF) {
            kinds.append(switch (tokens.ttype) {
                case StreamTokenizer.TT_NUMBER -> "n" + tokens.nval;
                case StreamTokenizer.TT_WORD -> "w" + tokens.sval;
                case '\'' -> "q" + tokens.sval;
                default -> String.valueOf((char) tokens.ttype);
            }).append(' ');
        }
        System.out.println(kinds + "" + tokens.lineno());

        PushbackReader back = new PushbackReader(new StringReader("bc"), 2);
        int first = back.read();
        back.unread(first);
        back.unread('a');
        char[] three = new char[3];
        System.out.println(back.read(three) + " " + new String(three));

        LineNumberReader lines = new LineNumberReader(new StringReader("one\r\ntwo\nthree"));
        for (String line; (line = lines.readLine()) != null; ) System.out.print(lines.getLineNumber() + line + " ");
        System.out.println();

        PipedInputStream in = new PipedInputStream(4);
        PipedOutputStream out = new PipedOutputStream(in);
        Thread writer = new Thread(() -> { try (out) { out.write(bytes("through a pipe")); } catch (IOException e) { throw new UncheckedIOException(e); } });
        writer.start();
        System.out.println(new String(in.readAllBytes(), StandardCharsets.UTF_8));
        writer.join();
    }
}
