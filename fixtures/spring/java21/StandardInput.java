import java.io.*;
import java.util.*;

/** System.in is a stream like any other, and a program can put another one in its place. */
public class StandardInput {
    private final InputStream kept;
    StandardInput(InputStream in) { kept = in; }
    static int first(InputStream in) throws IOException { return in.read(); }
    public static void main(String[] args) throws Exception {
        InputStream in = System.in;
        System.out.println(in == System.in);
        System.out.println((char) first(in) + " " + (char) System.in.read() + " " + (System.in.available() > 0));
        byte[] some = new byte[4];
        System.out.println(new StandardInput(System.in).kept.read(some) + " " + new String(some));
        System.out.println(System.in.getClass() + " " + System.in.markSupported());
        BufferedReader reader = new BufferedReader(new InputStreamReader(System.in));
        System.out.println(reader.readLine() + "|" + reader.readLine());
        System.setIn(new ByteArrayInputStream("17 other\nlast".getBytes()));
        Scanner scanner = new Scanner(System.in);
        System.out.println(scanner.nextInt() + scanner.next() + scanner.nextLine() + scanner.nextLine() + scanner.hasNext());
        System.setIn(in);
        System.out.println(System.in == in);
        System.out.println(new String(System.in.readAllBytes()));
        System.setIn(null);
        System.out.println(System.in);
    }
}
