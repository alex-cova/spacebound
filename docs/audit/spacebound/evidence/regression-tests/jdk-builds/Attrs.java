import java.nio.file.*;
import java.nio.file.attribute.*;
import javax.xml.parsers.DocumentBuilderFactory;

public class Attrs {
    public static void main(String[] args) throws Exception {
        Path f = Paths.get(args.length > 0 ? args[0] : "probe.txt");
        Path missing = f.resolveSibling("does-not-exist.txt");
        System.out.println("exists=" + Files.exists(f) + " missing=" + Files.exists(missing) + " notExists=" + Files.notExists(missing));
        BasicFileAttributes a = Files.readAttributes(f, BasicFileAttributes.class);
        System.out.println("size=" + a.size() + " regular=" + a.isRegularFile() + " dir=" + a.isDirectory());
        System.out.println("modified=" + a.lastModifiedTime().toMillis());
        System.out.println("created=" + a.creationTime().toMillis());
        PosixFileAttributes p = Files.readAttributes(f, PosixFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        System.out.println("perms=" + PosixFilePermissions.toString(p.permissions()));
        System.out.println("xml=" + (DocumentBuilderFactory.newInstance().getClass().getName() != null));
    }
}
