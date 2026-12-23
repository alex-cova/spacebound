import java.io.BufferedReader;
import java.io.File;
import java.io.FileReader;
import java.io.FileWriter;

public class BufLong {
    public static void main(String[] args) throws Exception {
        File f = File.createTempFile("sbaudit", ".txt");
        f.deleteOnExit();
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < 2000; i++) sb.append('a');
        try (FileWriter w = new FileWriter(f)) {
            w.write(sb.toString());
            w.write("\n");
            w.write("short\n");
        }
        try (BufferedReader r = new BufferedReader(new FileReader(f))) {
            String line1 = r.readLine();
            String line2 = r.readLine();
            System.out.println("len1=" + (line1 == null ? -1 : line1.length()));
            System.out.println("line2=" + line2);
            System.out.println("readerClass=" + r.getClass().getName());
        }
        FileReader fr = new FileReader(f);
        System.out.println("frClass=" + fr.getClass().getName());
        fr.close();
    }
}
