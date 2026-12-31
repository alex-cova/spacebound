import java.io.Console;

/** The console when input and output are redirected, and when they are a terminal. */
public class ConsoleProbe {
    public static void main(String[] args) {
        Console console = System.console();
        System.out.println("console=" + (console == null ? "null" : "terminal"));
        if (console == null) {
            return;
        }
        String encoding = System.getProperty("stdout.encoding");
        System.out.println("charsetMatches=" + (encoding == null || console.charset().name().equals(encoding)));
        String line = console.readLine();
        System.out.println("read=" + (line == null ? "null" : line));
        console.writer().println("wrote=console");
        console.writer().flush();
    }
}
