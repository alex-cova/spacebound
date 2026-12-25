import java.io.*;
import java.nio.*;
import java.nio.channels.*;
import java.nio.charset.*;
import java.nio.file.*;
import java.util.*;

public class FileContents {
    public static void main(String[] a) throws Exception {
        Path p = Files.createTempFile("sbnio", ".txt");
        Files.writeString(p, "héllo\nwörld\n");
        System.out.println(
                Files.readString(p).length() + " " + Files.size(p) + " " + Files.readAllLines(p));
        Files.write(p, List.of("x", "y"), StandardOpenOption.APPEND);
        System.out.println(
                new String(Files.readAllBytes(p), StandardCharsets.UTF_8).replace('\n', '|'));
        try (InputStream in = Files.newInputStream(p)) {
            System.out.println(
                    in.read()
                            + " "
                            + in.available()
                            + " "
                            + in.skip(3)
                            + " "
                            + in.readAllBytes().length);
        }
        try (OutputStream o = Files.newOutputStream(p)) {
            o.write(new byte[] {1, 2, 3});
            o.write(4);
        }
        System.out.println(Arrays.toString(Files.readAllBytes(p)));
        try (BufferedWriter w = Files.newBufferedWriter(p)) {
            for (int i = 0; i < 30000; i++) w.write("line " + i + "\n");
        }
        try (BufferedReader r = Files.newBufferedReader(p)) {
            int n = 0;
            long h = 0;
            for (String s; (s = r.readLine()) != null; ) {
                n++;
                h = h * 31 + s.hashCode();
            }
            System.out.println(n + " " + h + " " + Files.size(p));
        }
        Path q = p.resolveSibling(p.getFileName() + "2");
        Files.copy(p, q);
        System.out.println(
                Files.size(q)
                        + " "
                        + Arrays.equals(Files.readAllBytes(p), Files.readAllBytes(q))
                        + " "
                        + Files.mismatch(p, q));
        try {
            Files.copy(p, q);
        } catch (FileAlreadyExistsException e) {
            System.out.println("exists");
        }
        Files.copy(p, q, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.COPY_ATTRIBUTES);
        System.out.println(
                Files.getLastModifiedTime(q).toMillis() == Files.getLastModifiedTime(p).toMillis());
        System.out.println(
                Files.copy(
                                new ByteArrayInputStream(new byte[] {9, 8}),
                                q,
                                StandardCopyOption.REPLACE_EXISTING)
                        + " "
                        + Files.copy(q, new ByteArrayOutputStream()));
        try (FileChannel c =
                FileChannel.open(p, StandardOpenOption.READ, StandardOpenOption.WRITE)) {
            ByteBuffer b = ByteBuffer.allocate(8);
            System.out.println(
                    c.read(b) + " " + new String(b.array()) + " " + c.position() + " " + c.size());
            c.position(2);
            c.write(ByteBuffer.wrap("ZZ".getBytes()));
            c.truncate(6);
            b.clear();
            System.out.println(
                    c.read(b, 0)
                            + " "
                            + new String(b.array(), 0, 6)
                            + " "
                            + c.size()
                            + " "
                            + c.read(b, 100));
            ByteBuffer d = ByteBuffer.allocateDirect(16);
            d.putInt(7).putLong(-9L).putChar('é').put((byte) 5);
            d.flip();
            System.out.println(
                    d.getInt()
                            + " "
                            + d.getLong()
                            + " "
                            + d.getChar()
                            + " "
                            + d.get()
                            + " "
                            + d.isDirect()
                            + " "
                            + d.order(ByteOrder.LITTLE_ENDIAN).getInt(0));
            d.clear();
            d.putDouble(8, 1.5).putFloat(2, 2.5f).putShort(0, (short) -3);
            System.out.println(
                    d.getDouble(8)
                            + " "
                            + d.getFloat(2)
                            + " "
                            + d.getShort(0)
                            + " "
                            + d.asReadOnlyBuffer().isReadOnly()
                            + " "
                            + d.duplicate().slice(2, 3).remaining()
                            + " "
                            + d.order(ByteOrder.BIG_ENDIAN).getShort(0));
            try {
                d.asReadOnlyBuffer().put((byte) 1);
            } catch (ReadOnlyBufferException x) {
                System.out.println("ro");
            }
            d.clear();
            c.position(0);
            System.out.println(c.read(d) + " " + d.get(2));
            c.force(true);
            System.out.println(
                    c.transferTo(0, 4, Channels.newChannel(new ByteArrayOutputStream()))
                            + " "
                            + c.transferFrom(
                                    Channels.newChannel(
                                            new ByteArrayInputStream(new byte[] {65, 66})),
                                    6,
                                    5)
                            + " "
                            + c.size());
            try (FileLock l = c.lock()) {
                System.out.println(l.isValid() + " " + l.isShared());
            }
        }
        try {
            Files.readString(Path.of("/nope"));
        } catch (NoSuchFileException e) {
            System.out.println(e.getMessage());
        }
        try {
            Files.newInputStream(p, StandardOpenOption.WRITE);
        } catch (UnsupportedOperationException e) {
            System.out.println(e.getMessage());
        }
        try (FileInputStream in = new FileInputStream(p.toFile());
                FileOutputStream o = new FileOutputStream(q.toFile())) {
            System.out.println(
                    in.transferTo(o) + " " + in.getChannel().position() + " " + o.getFD().valid());
        }
        Files.writeString(p, "a:b\nc");
        EnumMap<StandardOpenOption, Integer> m = new EnumMap<>(StandardOpenOption.class);
        m.put(StandardOpenOption.SYNC, 1);
        EnumSet<StandardOpenOption> e =
                EnumSet.of(StandardOpenOption.READ, StandardOpenOption.APPEND);
        System.out.println(
                e
                        + " "
                        + m
                        + " "
                        + EnumSet.complementOf(e).size()
                        + " "
                        + EnumSet.allOf(StandardCopyOption.class)
                        + EnumSet.noneOf(StandardCopyOption.class)
                        + " "
                        + StandardCopyOption.class.getEnumConstants().length);
        NamedCopy u = new NamedCopy();
        u.a = 5;
        u.l = 11;
        NamedCopy v = (NamedCopy) u.clone();
        System.out.println((u != v) + " " + v.a + v.s + v.l + (v.b == u.b));
        Files.delete(p);
        Files.delete(q);
    }
}

class Copyable implements Cloneable {
    int a = 3;
    int[] b = {1};

    public Copyable clone() {
        try {
            return (Copyable) super.clone();
        } catch (CloneNotSupportedException e) {
            throw new AssertionError(e);
        }
    }
}

class NamedCopy extends Copyable {
    String s = "x";
    long l = 9;
}
