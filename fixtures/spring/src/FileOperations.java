import java.io.*;
import java.nio.file.*;
import java.nio.file.attribute.*;
import java.util.*;

public class FileOperations {
    static void files(File d) throws Exception {
        File f = new File(d, "a b.txt");
        System.out.println(
                f.createNewFile()
                        + " "
                        + f.createNewFile()
                        + " "
                        + f.exists()
                        + " "
                        + f.isFile()
                        + " "
                        + f.length()
                        + " "
                        + f.canRead()
                        + " "
                        + f.canWrite()
                        + " "
                        + f.canExecute());
        try (FileWriter w = new FileWriter(f)) {
            w.write("héllo");
        }
        System.out.println(
                f.length()
                        + " "
                        + f.setLastModified(1234567000L)
                        + " "
                        + f.lastModified()
                        + " "
                        + f.setExecutable(true)
                        + f.canExecute()
                        + " "
                        + f.getName()
                        + " "
                        + f.isHidden());
        File sub = new File(d, "x/y/z");
        System.out.println(
                sub.mkdir()
                        + " "
                        + sub.mkdirs()
                        + " "
                        + sub.isDirectory()
                        + " "
                        + sub.getParentFile().getName());
        String[] names = d.list();
        Arrays.sort(names);
        System.out.println(Arrays.toString(names) + " " + new File("/nope").list());
        File[] fs = d.listFiles(File::isDirectory);
        System.out.println(
                fs.length
                        + " "
                        + fs[0].getName()
                        + " "
                        + d.listFiles((dir, n) -> n.endsWith(".txt")).length);
        System.out.println(
                new File(d, "x/../a b.txt").getCanonicalPath().equals(f.getCanonicalPath())
                        + " "
                        + new File("/tmp/../nope/./q/../r").getCanonicalPath()
                        + " "
                        + new File("a//b/").getPath()
                        + " "
                        + new File("a").getAbsoluteFile().isAbsolute());
        File g = new File(d, "moved");
        System.out.println(
                f.renameTo(g)
                        + " "
                        + f.exists()
                        + " "
                        + g.exists()
                        + " "
                        + d.delete()
                        + " "
                        + g.delete()
                        + " "
                        + g.delete()
                        + " "
                        + g.compareTo(f)
                        + " "
                        + g.equals(new File(d, "moved"))
                        + " "
                        + new File(f.toURI()).equals(f)
                        + " "
                        + (d.getTotalSpace() > 0)
                        + " "
                        + (d.getUsableSpace() > 0));
        try {
            new File("/nope/x").createNewFile();
        } catch (IOException e) {
            System.out.println(e.getMessage());
        }
        try {
            new File("/nope/x").getCanonicalFile();
            File.createTempFile("ab", null);
        } catch (IllegalArgumentException e) {
            System.out.println(e.getMessage());
        }
        sub.delete();
        sub.getParentFile().delete();
        sub.getParentFile().getParentFile().delete();
    }

    public static void main(String[] a) throws Exception {
        Path d = Files.createTempDirectory("sbnio");
        files(d.toFile());
        Path p = Files.createFile(d.resolve("one.txt"));
        System.out.println(
                Files.exists(p)
                        + " "
                        + Files.size(p)
                        + " "
                        + Files.isRegularFile(p)
                        + " "
                        + Files.isDirectory(d)
                        + " "
                        + Files.notExists(d.resolve("n"))
                        + " "
                        + Files.isWritable(p)
                        + " "
                        + Files.isExecutable(p)
                        + " "
                        + Files.isHidden(d.resolve(".h")));
        try {
            Files.createFile(p);
        } catch (FileAlreadyExistsException e) {
            System.out.println(e.getMessage().equals(p.toString()) + " " + e.getClass());
        }
        try {
            Files.size(d.resolve("gone"));
        } catch (NoSuchFileException e) {
            System.out.println(e.getFile().endsWith("gone"));
        }
        try {
            Files.createDirectory(Path.of("/nope/x"));
        } catch (IOException e) {
            System.out.println(e);
        }
        Files.createDirectories(d.resolve("q/w/e"));
        try {
            Files.delete(d.resolve("q"));
        } catch (DirectoryNotEmptyException e) {
            System.out.println("not empty");
        }
        Files.setLastModifiedTime(p, FileTime.fromMillis(1600000000123L));
        System.out.println(
                Files.getLastModifiedTime(p) + " " + Files.getLastModifiedTime(p).toMillis());
        BasicFileAttributes at = Files.readAttributes(p, BasicFileAttributes.class);
        System.out.println(
                at.isRegularFile()
                        + " "
                        + at.isSymbolicLink()
                        + " "
                        + at.size()
                        + " "
                        + at.lastModifiedTime().toMillis()
                        + " "
                        + (at.fileKey() != null));
        Files.setPosixFilePermissions(p, PosixFilePermissions.fromString("rwxr-x---"));
        System.out.println(
                PosixFilePermissions.toString(Files.getPosixFilePermissions(p))
                        + " "
                        + (Files.getOwner(p).getName().length() > 0));
        Path l = Files.createSymbolicLink(d.resolve("link"), Path.of("one.txt"));
        System.out.println(
                Files.isSymbolicLink(l)
                        + " "
                        + Files.readSymbolicLink(l)
                        + " "
                        + l.toRealPath().getFileName()
                        + " "
                        + Files.isSameFile(l, p)
                        + " "
                        + Files.exists(l, LinkOption.NOFOLLOW_LINKS));
        Path h = Files.createLink(d.resolve("hard"), p);
        System.out.println(Files.isSameFile(h, p));
        List<String> seen = new ArrayList<>();
        try (DirectoryStream<Path> s = Files.newDirectoryStream(d)) {
            for (Path e : s) seen.add(e.getFileName().toString());
        }
        Collections.sort(seen);
        System.out.println(seen);
        Files.move(p, d.resolve("two"));
        System.out.println(Files.exists(p) + " " + Files.exists(d.resolve("two")));
        List<String> walk = new ArrayList<>();
        Files.walkFileTree(
                d,
                new SimpleFileVisitor<>() {
                    @Override
                    public FileVisitResult visitFile(Path f, BasicFileAttributes x)
                            throws IOException {
                        walk.add("f " + d.relativize(f));
                        Files.delete(f);
                        return FileVisitResult.CONTINUE;
                    }

                    @Override
                    public FileVisitResult postVisitDirectory(Path f, IOException x)
                            throws IOException {
                        walk.add("d " + d.relativize(f));
                        Files.delete(f);
                        return FileVisitResult.CONTINUE;
                    }
                });
        Collections.sort(walk);
        System.out.println(walk + " " + Files.deleteIfExists(d) + " " + Files.exists(d));
        Path t = Files.createTempFile("ab", ".x");
        System.out.println(
                t.getFileName().toString().startsWith("ab")
                        + " "
                        + t.toString().endsWith(".x")
                        + " "
                        + Files.deleteIfExists(t));
        File tf = File.createTempFile("abc", ".y");
        System.out.println(tf.getName().endsWith(".y") + " " + tf.delete());
    }
}
