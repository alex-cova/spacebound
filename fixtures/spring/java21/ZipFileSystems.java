import java.io.IOException;
import java.net.URI;
import java.nio.file.FileSystem;
import java.nio.file.FileSystemNotFoundException;
import java.nio.file.FileSystems;
import java.nio.file.Files;
import java.nio.file.NoSuchFileException;
import java.nio.file.Path;
import java.nio.file.ProviderNotFoundException;
import java.nio.file.spi.FileSystemProvider;
import java.util.Map;
import java.util.zip.ZipFile;

/** Zip files as file systems. The JDK finds their provider as a service of a module. */
public class ZipFileSystems {
    private static String plain(Object text) {
        return text.toString().replaceAll("zips\\d+", "zips");
    }

    public static void main(String[] args) throws IOException {
        for (FileSystemProvider provider : FileSystemProvider.installedProviders()) {
            // The image of the JDK, which a native program has not.
            if (!provider.getScheme().equals("jrt")) {
                System.out.println(provider.getScheme());
            }
        }
        Path zip = Files.createTempDirectory("zips").resolve("t.zip");
        URI uri = URI.create("jar:" + zip.toUri());
        try (FileSystem files = FileSystems.newFileSystem(uri, Map.of("create", "true"))) {
            Files.createDirectories(files.getPath("/a/b"));
            Files.writeString(files.getPath("/a/b/c.txt"), "hello\nzip");
            Files.writeString(files.getPath("top"), "t".repeat(5000));
            System.out.println(plain(files) + " " + files.isOpen() + " " + files.isReadOnly() + " "
                    + files.getSeparator() + " " + files.getRootDirectories().iterator().next());
            System.out.println(FileSystems.getFileSystem(uri) == files);
            System.out.println(plain(Path.of(URI.create(uri + "!/a/b")).toUri()));
        }
        System.out.println(Files.size(zip));
        try (FileSystem files = FileSystems.newFileSystem(zip)) {
            try (var walk = Files.walk(files.getPath("/"))) {
                for (Path path : (Iterable<Path>) walk.sorted()::iterator) {
                    System.out.println(path + " " + (Files.isDirectory(path) ? "directory" : Files.size(path)) + " "
                            + plain(path.toUri()));
                }
            }
            System.out.println(Files.readAllLines(files.getPath("a", "b", "c.txt")));
            Path out = zip.resolveSibling("out");
            Files.copy(files.getPath("top"), out);
            System.out.println(Files.size(out));
            Files.delete(files.getPath("top"));
            Files.move(files.getPath("/a/b/c.txt"), files.getPath("/d.txt"));
            try {
                Files.delete(files.getPath("/none"));
            } catch (NoSuchFileException e) {
                System.out.println(e);
            }
        }
        try (ZipFile file = new ZipFile(zip.toFile())) {
            file.stream().forEach(entry -> System.out.println(entry + " " + entry.getSize()));
        }
        try {
            FileSystems.getFileSystem(uri);
        } catch (FileSystemNotFoundException e) {
            System.out.println(e);
        }
        try {
            Path.of(URI.create("ftp://x/y"));
        } catch (FileSystemNotFoundException e) {
            System.out.println(e);
        }
        try {
            FileSystems.newFileSystem(URI.create("foo:bar"), Map.of());
        } catch (ProviderNotFoundException e) {
            System.out.println(e);
        }
    }
}
