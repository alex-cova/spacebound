import java.io.File;
import java.nio.file.Files;
import java.nio.file.Path;

/** Files that go away with the program, after its shutdown hooks. */
public class EndingFiles {
    public static void main(String[] args) throws Exception {
        Path directory = Path.of(args.length > 0 ? args[0] : System.getProperty("java.io.tmpdir")).resolve("ending-files");
        if (Files.exists(directory)) {
            throw new AssertionError("still there");
        }
        Files.createDirectory(directory);
        File inside = new File(directory.toFile(), "inside.txt");
        directory.toFile().deleteOnExit();
        inside.deleteOnExit();
        Files.writeString(inside.toPath(), "text");
        Runtime.getRuntime().addShutdownHook(new Thread(() -> System.out.println("hook: " + inside.exists())));
        System.out.println(inside.exists());
        // Run the program twice: the second one fails if the first left it.
    }
}
