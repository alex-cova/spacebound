import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.NoSuchFileException;
import java.nio.file.Path;
import java.nio.file.attribute.BasicFileAttributeView;
import java.nio.file.attribute.BasicFileAttributes;
import java.nio.file.attribute.FileTime;
import java.util.concurrent.TimeUnit;

/** File timestamps through NIO: seconds, nanoseconds, symlinks and errors. */
public class Timestamps {
    public static void main(String[] args) throws Exception {
        Path dir = Files.createTempDirectory("spacebound-times");
        Path file = Files.createFile(dir.resolve("file"));
        Path subdir = Files.createDirectory(dir.resolve("subdir"));
        Path link = Files.createSymbolicLink(dir.resolve("link"), file.getFileName());
        try {
            long seconds = 1_600_000_000L;
            long nanos = 123_456_789L;
            FileTime modified = FileTime.from(seconds, TimeUnit.SECONDS);
            FileTime accessed = FileTime.from(seconds + 100, TimeUnit.SECONDS);
            Files.setLastModifiedTime(file, modified);
            BasicFileAttributes basic = Files.readAttributes(file, BasicFileAttributes.class);
            System.out.println("seconds=" + (basic.lastModifiedTime().to(TimeUnit.SECONDS) == seconds));

            BasicFileAttributeView view = Files.getFileAttributeView(file, BasicFileAttributeView.class);
            FileTime precise = FileTime.from(seconds * 1_000_000_000L + nanos, TimeUnit.NANOSECONDS);
            view.setTimes(precise, accessed, null);
            BasicFileAttributes exact = view.readAttributes();
            System.out.println("modified=" + exact.lastModifiedTime().to(TimeUnit.NANOSECONDS));
            System.out.println("accessed=" + exact.lastAccessTime().to(TimeUnit.NANOSECONDS));

            try {
                FileTime linkTime = FileTime.from(seconds + 200, TimeUnit.SECONDS);
                Files.getFileAttributeView(link, BasicFileAttributeView.class, LinkOption.NOFOLLOW_LINKS)
                        .setTimes(linkTime, null, null);
                FileTime linkModified = Files.readAttributes(link, BasicFileAttributes.class,
                        LinkOption.NOFOLLOW_LINKS).lastModifiedTime();
                FileTime targetModified = Files.readAttributes(file, BasicFileAttributes.class).lastModifiedTime();
                System.out.println("link=" + linkModified.to(TimeUnit.SECONDS));
                System.out.println("targetUnchanged=" + (targetModified.to(TimeUnit.NANOSECONDS)
                        == precise.to(TimeUnit.NANOSECONDS)));
            } catch (java.io.IOException error) {
                System.out.println("linkError=" + error.getClass().getName());
            }

            FileTime directoryTime = FileTime.from(seconds + 300, TimeUnit.SECONDS);
            Files.setLastModifiedTime(subdir, directoryTime);
            System.out.println("directory=" + Files.getLastModifiedTime(subdir).to(TimeUnit.SECONDS));

            try {
                Files.setLastModifiedTime(dir.resolve("missing"), modified);
                System.out.println("missing=none");
            } catch (NoSuchFileException e) {
                System.out.println("missing=NoSuchFileException");
            }
        } finally {
            Files.deleteIfExists(link);
            Files.deleteIfExists(subdir);
            Files.deleteIfExists(file);
            Files.deleteIfExists(dir);
        }
    }
}
