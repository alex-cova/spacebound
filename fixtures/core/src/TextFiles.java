import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;

/** Whole files as strings, which newer JDKs read and write through their own access to <code>String</code>. */
public class TextFiles {
    public static void main(String[] args) throws IOException {
        Path file = Files.createTempFile("text", ".txt");
        try {
            for (var charset : new java.nio.charset.Charset[] {
                    StandardCharsets.UTF_8, StandardCharsets.ISO_8859_1, StandardCharsets.US_ASCII}) {
                for (String text : new String[] {"", "plain", "caf\u00e9", "snow \u2603", "lone \ud800"}) {
                    try {
                        Files.writeString(file, text, charset);
                        String read = Files.readString(file, charset);
                        System.out.println(charset + " " + Files.size(file) + " " + read.length() + " " + read.equals(text));
                    } catch (IOException bad) {
                        System.out.println(charset + " " + bad.getClass().getName() + " " + bad.getMessage());
                    }
                }
            }
            Files.write(file, new byte[] {'a', (byte) 0xff, 'b'});
            try {
                System.out.println(Files.readString(file));
            } catch (IOException bad) {
                System.out.println(bad.getClass().getName() + " " + bad.getMessage());
            }
            System.out.println(Files.readAllLines(file, StandardCharsets.ISO_8859_1));
        } finally {
            Files.delete(file);
        }
        System.getLogger("text").log(System.Logger.Level.DEBUG, "not shown");
    }
}
