import java.io.File;
import java.net.URI;
import java.nio.file.*;

public class FilePaths {
    public static void main(String[] a) throws Exception {
        Path p = Path.of("/a/b/../c/./d.txt");
        System.out.println(
                p
                        + " "
                        + p.normalize()
                        + " "
                        + p.getFileName()
                        + " "
                        + p.getParent()
                        + " "
                        + p.getNameCount()
                        + " "
                        + p.getRoot()
                        + " "
                        + p.isAbsolute());
        Path r = Paths.get("x", "y", "z");
        System.out.println(
                r
                        + " "
                        + r.resolve("q")
                        + " "
                        + r.resolveSibling("w")
                        + " "
                        + r.subpath(1, 3)
                        + " "
                        + r.startsWith("x")
                        + " "
                        + r.endsWith("y/z")
                        + " "
                        + Path.of("/a/b").relativize(Path.of("/a/c/d")));
        System.out.println(
                p.toFile()
                        + " "
                        + new File("k/e").toPath()
                        + " "
                        + p.equals(Path.of("/a/b/../c/./d.txt"))
                        + " "
                        + p.compareTo(r)
                        + " "
                        + (p.hashCode() == Path.of(p.toString()).hashCode()));
        System.out.println(
                Path.of("/tmp/x y").toUri()
                        + " "
                        + Path.of(URI.create("file:///tmp/a%20b"))
                        + " "
                        + r.toAbsolutePath().isAbsolute());
        for (Path e : p) System.out.print(e + ";");
        System.out.println();
        System.out.println(
                Files.exists(Path.of("/tmp"))
                        + " "
                        + Files.isDirectory(Path.of("/tmp"))
                        + " "
                        + Files.exists(Path.of("/nope"))
                        + " "
                        + Files.isReadable(Path.of("/tmp")));
        try {
            Path.of("a\0b");
        } catch (InvalidPathException e) {
            System.out.println(e.getReason());
        }
        System.out.println(
                p.getFileSystem().getSeparator()
                        + FileSystems.getDefault().getPath("m", "n")
                        + FileSystems.getDefault().isOpen());
    }
}
