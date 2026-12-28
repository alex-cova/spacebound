import java.net.*;
import java.nio.ByteBuffer;
import java.util.*;
import javax.naming.*;
import javax.naming.directory.*;

/** Looks names up with JNDI's DNS provider, at a server of its own. */
public class NamesByDns {
    static void text(ByteBuffer out, String name) {
        for (var part : name.split("\\.")) {
            out.put((byte) part.length());
            out.put(part.getBytes());
        }
        out.put((byte) 0);
    }

    /** Answers one question after the other. */
    static void serve(DatagramSocket socket) {
        var buffer = new byte[512];
        try {
            while (true) {
                var packet = new DatagramPacket(buffer, buffer.length);
                socket.receive(packet);
                var in = ByteBuffer.wrap(buffer, 0, packet.getLength());
                short id = in.getShort();
                in.position(12);
                var name = new StringJoiner(".");
                for (int n; (n = in.get()) != 0;) {
                    var part = new byte[n];
                    in.get(part);
                    name.add(new String(part));
                }
                int type = in.getShort();
                int end = in.position() + 2;
                var records = new ArrayList<byte[]>();
                if (name.toString().equals("shop.test")) {
                    var data = ByteBuffer.allocate(200);
                    switch (type) {
                        case 1 -> records.add(new byte[] {10, 0, 0, 7});
                        case 15 -> {
                            data.putShort((short) 5);
                            text(data, "mail.shop.test");
                            records.add(Arrays.copyOf(data.array(), data.position()));
                            data.clear();
                            data.putShort((short) 9);
                            text(data, "spare.shop.test");
                            records.add(Arrays.copyOf(data.array(), data.position()));
                        }
                        case 16 -> {
                            data.put((byte) 12).put("v=spf1 a b c".getBytes());
                            records.add(Arrays.copyOf(data.array(), data.position()));
                        }
                        case 33 -> {
                            data.putShort((short) 1).putShort((short) 2).putShort((short) 443);
                            text(data, "www.shop.test");
                            records.add(Arrays.copyOf(data.array(), data.position()));
                        }
                        default -> { }
                    }
                }
                var out = ByteBuffer.allocate(512);
                boolean known = name.toString().endsWith("shop.test");
                out.putShort(id).putShort((short) (known ? 0x8580 : 0x8583)).putShort((short) 1).putShort((short) records.size()).putInt(0);
                out.put(buffer, 12, end - 12);
                for (var record : records) {
                    out.putShort((short) 0xC00C).putShort((short) type).putShort((short) 1).putInt(60).putShort((short) record.length).put(record);
                }
                socket.send(new DatagramPacket(out.array(), out.position(), packet.getSocketAddress()));
            }
        } catch (Exception e) {
            // Closed.
        }
    }

    public static void main(String[] args) throws Exception {
        try (var socket = new DatagramSocket(0, InetAddress.getByName("127.0.0.1"))) {
            var server = new Thread(() -> serve(socket));
            server.setDaemon(true);
            server.start();
            var settings = new Hashtable<String, String>();
            settings.put(Context.INITIAL_CONTEXT_FACTORY, "com.sun.jndi.dns.DnsContextFactory");
            settings.put(Context.PROVIDER_URL, "dns://127.0.0.1:" + socket.getLocalPort());
            DirContext context = new InitialDirContext(settings);
            for (var type : List.of("A", "MX", "TXT", "SRV", "AAAA")) {
                Attributes found = context.getAttributes("shop.test", new String[] {type});
                var values = new TreeSet<String>();
                for (var all = found.getAll(); all.hasMore();) {
                    for (var each = all.next().getAll(); each.hasMore();) {
                        values.add(each.next().toString());
                    }
                }
                System.out.println(type + " " + found.size() + " " + values);
            }
            try {
                context.getAttributes("nobody.test", new String[] {"A"});
            } catch (NameNotFoundException e) {
                System.out.println(e.getMessage() + " " + e.getRemainingName());
            }
            context.close();
        }
    }
}
