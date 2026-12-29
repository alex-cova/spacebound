import java.nio.file.*;
import java.nio.file.attribute.*;
public class Created {
    public static void main(String[] args) throws Exception {
        System.out.println(Files.readAttributes(Paths.get(args[0]), BasicFileAttributes.class).creationTime().toMillis());
    }
}
