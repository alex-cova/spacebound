import java.nio.ByteBuffer;
import java.util.Random;
import java.util.zip.Adler32;
import java.util.zip.CRC32;
import java.util.zip.CRC32C;
import java.util.zip.Checksum;

/** The checksums of java.util.zip: known values, every short length at every start, pieces, and a long text. */
public class Checksums {
    public static void main(String[] args) {
        byte[] known = "123456789".getBytes();
        byte[] random = new byte[70000], high = new byte[20000];
        new Random(5).nextBytes(random);
        java.util.Arrays.fill(high, (byte) -1);
        for (Checksum c : new Checksum[] {new CRC32(), new CRC32C(), new Adler32()}) {
            String name = c.getClass().getSimpleName();
            c.update(known, 0, known.length);
            System.out.println(name + " " + Long.toHexString(c.getValue()));
            long all = 0;
            for (int from = 0; from < 9; from++) {
                for (int count = 0; count < 40; count++) {
                    c.reset();
                    c.update(random, from, count);
                    c.update(count);
                    all = all * 31 + c.getValue();
                    c.reset();
                    c.update(ByteBuffer.wrap(random, from, count));
                    ByteBuffer direct = ByteBuffer.allocateDirect(64).put(random, from, count).flip();
                    c.update(direct);
                    all = all * 31 + c.getValue() + direct.position();
                }
            }
            System.out.println(all);
            c.reset();
            c.update(random, 0, random.length);
            long whole = c.getValue();
            c.reset();
            for (int at = 0, step = 1; at < random.length; at += step, step = Math.min(step * 2 + 1, random.length - at)) { c.update(random, at, step); }
            System.out.println(whole + " " + (whole == c.getValue()));
            c.reset();
            c.update(high, 0, high.length);
            c.update(high, 0, high.length);
            System.out.println(c.getValue());
            c.reset();
            byte[] million = new byte[1 << 20];
            for (int i = 0; i < 300; i++) { c.update(million, 0, million.length); }
            System.out.println(c.getValue());
        }
    }
}
