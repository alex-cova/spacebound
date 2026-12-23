import java.io.BufferedReader;
import java.io.File;
import java.io.FileReader;
import java.io.FileWriter;

public class BufSimple {
    public static void main(String[] args) throws Exception {
        File f = File.createTempFile("sbbuf", ".txt");
        f.deleteOnExit();
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < 2000; i++) sb.append('a');
        FileWriter w = new FileWriter(f);
        w.write(sb.toString());
        w.write("\nend\n");
        w.close();
        BufferedReader r = new BufferedReader(new FileReader(f));
        String line1 = r.readLine();
        String line2 = r.readLine();
        r.close();
        System.out.println("len1=" + (line1 == null ? -1 : line1.length()));
        System.out.println("line2=" + line2);
    }
}
