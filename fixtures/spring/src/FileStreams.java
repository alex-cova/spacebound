import java.io.BufferedOutputStream;
import java.io.BufferedReader;
import java.io.BufferedWriter;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.EOFException;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.io.FileReader;
import java.io.FileWriter;
import java.io.IOException;
import java.io.OutputStream;
import java.io.PushbackInputStream;
import java.io.SequenceInputStream;
import java.io.StringWriter;
import java.io.Writer;
import java.net.URLDecoder;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.CharBuffer;
import java.nio.ReadOnlyBufferException;
import java.nio.charset.CharacterCodingException;
import java.nio.charset.Charset;
import java.nio.charset.IllegalCharsetNameException;
import java.nio.charset.StandardCharsets;
import java.nio.charset.UnsupportedCharsetException;
import java.util.Arrays;
import java.util.Properties;

/** File streams, data streams, byte buffers, charsets and stored properties. */
public class FileStreams {
    static void files() throws Exception {
        File f = File.createTempFile("sbio", ".txt");
        try (OutputStream o = new BufferedOutputStream(new FileOutputStream(f))) {
            for (int i = 0; i < 20000; i++) o.write(i);
            o.write("end\n".getBytes(StandardCharsets.UTF_8));
        }
        System.out.println(f.length());
        try (FileInputStream in = new FileInputStream(f)) {
            System.out.println(
                    in.read()
                            + " "
                            + in.read()
                            + " "
                            + in.available()
                            + " "
                            + in.skip(10)
                            + " "
                            + in.read());
            byte[] all = in.readAllBytes();
            System.out.println(all.length + " " + Arrays.hashCode(all) + " " + in.read());
            in.close();
            try {
                in.read();
            } catch (IOException e) {
                System.out.println(e.getMessage());
            }
        }
        try (Writer w = new FileWriter(f, true)) {
            w.write("more é€");
        }
        try (Writer w = new BufferedWriter(new FileWriter(f))) {
            w.write("line é1");
            w.write('\n');
            w.append("2😀").append("\r\n");
            w.write("last");
        }
        try (BufferedReader r = new BufferedReader(new FileReader(f))) {
            for (String s; (s = r.readLine()) != null; ) System.out.println(s + " " + s.length());
        }
        try {
            new FileInputStream("/nope/x");
        } catch (FileNotFoundException e) {
            System.out.println(e.getMessage());
        }
        try {
            new FileOutputStream(new File("/tmp"));
        } catch (IOException e) {
            System.out.println(e);
        }
        System.out.println(f.delete());
    }

    static void data() throws Exception {
        ByteArrayOutputStream bo = new ByteArrayOutputStream();
        DataOutputStream d = new DataOutputStream(bo);
        d.writeInt(-5);
        d.writeUTF("hé");
        d.writeDouble(2.5);
        d.writeLong(1L << 40);
        d.writeShort(-2);
        DataInputStream di = new DataInputStream(new ByteArrayInputStream(bo.toByteArray()));
        System.out.println(
                di.readInt()
                        + di.readUTF()
                        + di.readDouble()
                        + " "
                        + di.readLong()
                        + " "
                        + di.readShort());
        try {
            di.readInt();
        } catch (EOFException e) {
            System.out.println(e);
        }
        PushbackInputStream pb =
                new PushbackInputStream(
                        new SequenceInputStream(
                                new ByteArrayInputStream(new byte[] {1, 2}),
                                new ByteArrayInputStream(new byte[] {3})));
        int k = pb.read();
        pb.unread(k);
        System.out.println(Arrays.toString(pb.readAllBytes()));
    }

    static void buffers() throws Exception {
        ByteBuffer b = ByteBuffer.allocate(40);
        b.putInt(1)
                .putLong(-2)
                .putShort((short) 3)
                .put((byte) 4)
                .putChar('é')
                .putDouble(1.25)
                .putFloat(-3f);
        b.flip();
        System.out.println(
                b
                        + " "
                        + b.getInt()
                        + b.getLong()
                        + b.getShort()
                        + b.get()
                        + b.getChar()
                        + b.getDouble()
                        + b.getFloat()
                        + " "
                        + b.hasRemaining());
        b.clear();
        b.order(ByteOrder.LITTLE_ENDIAN).putInt(258);
        System.out.println(Arrays.toString(Arrays.copyOf(b.array(), 4)) + b.order());
        try {
            b.position(41);
        } catch (IllegalArgumentException e) {
            System.out.println(e.getMessage());
        }
        ByteBuffer x = ByteBuffer.wrap("abcdefghijkl".getBytes()),
                y = ByteBuffer.wrap("abcdefghijkz".getBytes());
        System.out.println(
                x.equals(y)
                        + " "
                        + x.compareTo(y)
                        + " "
                        + x.duplicate().equals(x)
                        + " "
                        + x.hashCode()
                        + " "
                        + x.slice(2, 3).remaining()
                        + ByteBuffer.allocate(12).put(x).position());
        try {
            x.asReadOnlyBuffer().put(0, (byte) 1);
        } catch (ReadOnlyBufferException e) {
            System.out.println(e);
        }
    }

    static void charsets() throws Exception {
        for (String n : new String[] {"UTF-8", "latin1", "us-ascii", "UTF-16", "utf-16le"}) {
            Charset c = Charset.forName(n);
            System.out.println(
                    c
                            + " "
                            + c.aliases().size()
                            + " "
                            + c.name()
                            + " "
                            + Arrays.toString("a€é😀".getBytes(c))
                            + " "
                            + new String("héy€".getBytes(c), c).length()
                            + " "
                            + c.newEncoder().canEncode('€'));
            CharBuffer cb = c.decode(c.encode("xyzé"));
            System.out.println(
                    cb + " " + cb.length() + " " + cb.charAt(1) + new StringBuilder().append(cb));
        }
        try {
            Charset.forName("no-such");
        } catch (UnsupportedCharsetException e) {
            System.out.println(e);
        }
        try {
            Charset.forName("a b");
        } catch (IllegalCharsetNameException e) {
            System.out.println(e);
        }
        System.out.println(
                Charset.defaultCharset()
                        + " "
                        + StandardCharsets.UTF_8.equals(Charset.forName("utf8"))
                        + " "
                        + StandardCharsets.UTF_8.compareTo(StandardCharsets.UTF_16)
                        + " "
                        + StandardCharsets.UTF_8.contains(StandardCharsets.US_ASCII));
        try {
            StandardCharsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(new byte[] {65, -1}));
        } catch (CharacterCodingException e) {
            System.out.println(e);
        }
    }

    static void properties() throws Exception {
        Properties p = new Properties();
        p.setProperty("k é", "v=1\n#");
        p.setProperty("b", " x");
        StringWriter sw = new StringWriter();
        p.store(sw, "note");
        String[] ls = sw.toString().split("\n");
        Arrays.sort(ls);
        for (String l : ls) if (!l.startsWith("#") || l.equals("#note")) System.out.println(l);
        ByteArrayOutputStream po = new ByteArrayOutputStream();
        p.store(po, null);
        Properties q = new Properties();
        q.load(new ByteArrayInputStream(po.toByteArray()));
        System.out.println(q.equals(p) + " " + q.stringPropertyNames().size());
        System.out.println(
                URLDecoder.decode("a%20b+c%C3%A9", StandardCharsets.UTF_8)
                        + URLDecoder.decode("%41", "UTF-8"));
    }

    public static void main(String[] args) throws Exception {
        files();
        data();
        buffers();
        charsets();
        properties();
    }
}
