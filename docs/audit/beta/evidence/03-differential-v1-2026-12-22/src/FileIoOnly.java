import java.io.File;
import java.io.FileReader;
import java.io.FileWriter;

public class FileIoOnly {
    public static void main(String[] args) throws Exception {
        File f = File.createTempFile("sbfileio", ".txt");
        f.deleteOnExit();
        FileWriter w = new FileWriter(f);
        w.write("hello-file");
        w.close();
        FileReader r = new FileReader(f);
        char[] buf = new char[32];
        int n = r.read(buf);
        r.close();
        System.out.println("n=" + n);
        System.out.println("text=" + new String(buf, 0, n));
        System.out.println("exists=" + f.exists());
        System.out.println("deleted=" + f.delete());
    }
}
