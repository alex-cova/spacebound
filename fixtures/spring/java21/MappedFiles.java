import java.io.RandomAccessFile;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.MappedByteBuffer;
import java.nio.ReadOnlyBufferException;
import java.nio.channels.FileChannel;
import java.nio.channels.FileChannel.MapMode;
import java.nio.channels.NonWritableChannelException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.util.stream.Collectors;
import java.util.stream.IntStream;

/** Files mapped into memory, and the direct buffers around them. */
public class MappedFiles {
    static void views(Path file) throws Exception {
        try (FileChannel channel = FileChannel.open(file, StandardOpenOption.READ, StandardOpenOption.WRITE)) {
            MappedByteBuffer map = channel.map(MapMode.READ_WRITE, 0, channel.size());
            System.out.println(map.capacity() + " " + map.isDirect() + " " + map.order() + " " + map.isReadOnly());
            System.out.println(StandardCharsets.UTF_8.decode(map.slice(0, 5)));
            map.put(0, (byte) 'J').putInt(8, 0x41424344);
            map.order(ByteOrder.LITTLE_ENDIAN).putLong(16, 0x3031323334353637L);
            map.force();
            map.load();
            System.out.println(map.isLoaded());
            System.out.println(Files.readString(file).replace('\n', '|'));

            MappedByteBuffer grown = channel.map(MapMode.READ_WRITE, 5000, 100);
            System.out.println("size " + channel.size() + " " + grown.get(99));
            grown.put(99, (byte) 7);
            grown.force(90, 10);
            MappedByteBuffer own = channel.map(MapMode.PRIVATE, 0, 10);
            own.put(0, (byte) 'X');
            System.out.println((char) own.get(0) + " " + (char) map.get(0));
            MappedByteBuffer fixed = channel.map(MapMode.READ_ONLY, 5000, 100);
            System.out.println(fixed.get(99) + " " + fixed.isReadOnly());
            try {
                fixed.put(0, (byte) 1);
            } catch (ReadOnlyBufferException e) {
                System.out.println("only to read");
            }
            try {
                channel.map(MapMode.READ_ONLY, 0, 1L << 31);
            } catch (IllegalArgumentException e) {
                System.out.println(e.getMessage());
            }
        }
        try (FileChannel channel = FileChannel.open(file, StandardOpenOption.READ)) {
            channel.map(MapMode.READ_WRITE, 0, 1);
        } catch (NonWritableChannelException e) {
            System.out.println("not open for writing");
        }
    }

    static void lines(Path file) throws Exception {
        Files.writeString(file, IntStream.range(0, 20000).mapToObj(i -> "line " + i).collect(Collectors.joining("\n")));
        try (var lines = Files.lines(file)) {
            System.out.println(lines.parallel().mapToInt(String::length).sum());
        }
        try (var lines = Files.lines(file)) {
            System.out.println(lines.parallel().filter(line -> line.endsWith("99")).skip(3).findFirst().get());
        }
    }

    static void scatter(Path file) throws Exception {
        try (RandomAccessFile access = new RandomAccessFile(file.toFile(), "rw")) {
            FileChannel channel = access.getChannel();
            channel.truncate(0);
            ByteBuffer[] parts = {
                ByteBuffer.wrap("one,".getBytes()), ByteBuffer.allocateDirect(4).putInt(0, 0x74776f2c),
                ByteBuffer.wrap("three".getBytes()),
            };
            System.out.println(channel.write(parts) + " " + channel.position());
            ByteBuffer[] into = {ByteBuffer.allocate(6), ByteBuffer.allocateDirect(20)};
            channel.position(0);
            System.out.println(channel.read(into) + " " + new String(into[0].array()) + " " + into[1].position());
        }
    }

    public static void main(String[] args) throws Exception {
        Path file = Files.createTempFile("mapped", ".txt");
        try {
            Files.writeString(file, "Hello mapped files\nof the JVM and others\n");
            views(file);
            lines(file);
            scatter(file);
        } finally {
            Files.delete(file);
        }
    }
}
