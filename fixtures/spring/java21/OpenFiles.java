import java.io.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.util.zip.*;

public class OpenFiles {
    static byte[] bytes(String text) { return text.getBytes(StandardCharsets.UTF_8); }

    public static void main(String[] args) throws Exception {
        Path path = Files.createTempFile("open", ".bin");
        try (RandomAccessFile file = new RandomAccessFile(path.toFile(), "rw")) {
            file.writeInt(42);
            file.writeUTF("text");
            file.writeDouble(1.25);
            file.seek(4);
            System.out.println(file.readUTF() + " " + file.readDouble() + " " + file.length() + " " + file.getFilePointer());
            file.seek(0);
            System.out.println(file.readInt());
            file.setLength(2);
            System.out.println(file.length());
        } finally {
            Files.delete(path);
        }

        Adler32 adler = new Adler32();
        adler.update(bytes("Spacebound"));
        CRC32C crc = new CRC32C();
        crc.update(bytes("Spacebound"));
        System.out.println(Long.toHexString(adler.getValue()) + " " + Long.toHexString(crc.getValue()));
        CheckedInputStream checked = new CheckedInputStream(new ByteArrayInputStream(bytes("Spacebound")), new CRC32());
        checked.readAllBytes();
        System.out.println(Long.toHexString(checked.getChecksum().getValue()));
    }
}
