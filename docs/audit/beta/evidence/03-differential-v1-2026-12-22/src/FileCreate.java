import java.io.File;

public class FileCreate {
    public static void main(String[] args) throws Exception {
        File f = File.createTempFile("sbcreate", ".txt");
        System.out.println("deleted=" + f.delete());
    }
}
