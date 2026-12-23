import java.io.BufferedReader;
import java.io.File;
import java.io.FileReader;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;

public class BuiltinHeaders {
    public static void main(String[] args) throws Exception {
        AtomicInteger ai = new AtomicInteger(1);
        System.out.println("aiClass=" + ai.getClass().getName());
        AtomicLong al = new AtomicLong(1);
        System.out.println("alGet=" + al.get());
        try {
            System.out.println("alClass=" + al.getClass().getName());
        } catch (Throwable t) {
            System.out.println("alClassFail=" + t.getClass().getName());
        }
        File f = File.createTempFile("sbhdr", ".txt");
        FileReader fr = new FileReader(f);
        try {
            System.out.println("frClass=" + fr.getClass().getName());
        } catch (Throwable t) {
            System.out.println("frClassFail=" + t.getClass().getName());
        }
        BufferedReader br = new BufferedReader(fr);
        try {
            System.out.println("brClass=" + br.getClass().getName());
        } catch (Throwable t) {
            System.out.println("brClassFail=" + t.getClass().getName());
        }
        br.close();
        f.delete();
    }
}
