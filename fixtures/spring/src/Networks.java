import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.NetworkInterface;
import java.net.SocketAddress;
import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.nio.ByteBuffer;
import java.nio.channels.DatagramChannel;
import java.nio.charset.StandardCharsets;
import java.util.Collections;

/** Datagrams, selectable channels and network interface enumeration. */
public class Networks {
    public static void main(String[] args) throws Exception {
        try (DatagramSocket a = new DatagramSocket(0, InetAddress.getByName("127.0.0.1"));
             DatagramSocket b = new DatagramSocket(0, InetAddress.getByName("127.0.0.1"))) {
            a.setSoTimeout(1000);
            b.setSoTimeout(1000);
            byte[] sent = "hello-dgram".getBytes(StandardCharsets.UTF_8);
            a.send(new DatagramPacket(sent, sent.length, new InetSocketAddress("127.0.0.1", b.getLocalPort())));
            byte[] buf = new byte[64];
            DatagramPacket got = new DatagramPacket(buf, buf.length);
            b.receive(got);
            System.out.println("udp=" + new String(got.getData(), 0, got.getLength(), StandardCharsets.UTF_8)
                + " " + (got.getPort() == a.getLocalPort()) + " " + got.getAddress().getHostAddress());
        }
        try (DatagramChannel channel = DatagramChannel.open()) {
            channel.bind(new InetSocketAddress("127.0.0.1", 0));
            int port = ((InetSocketAddress) channel.getLocalAddress()).getPort();
            channel.send(ByteBuffer.wrap(new byte[] {1, 2, 3, 4}), new InetSocketAddress("127.0.0.1", port));
            ByteBuffer buf = ByteBuffer.allocate(8);
            SocketAddress from = channel.receive(buf);
            System.out.println("channel=" + buf.position() + " " + (from != null));
        }
        NetworkInterface loop = NetworkInterface.getByInetAddress(InetAddress.getLoopbackAddress());
        System.out.println("loop=" + (loop != null) + " " + loop.isLoopback() + " " + loop.isUp() + " "
            + (loop.getMTU() > 0) + " " + (NetworkInterface.getByName(loop.getName()) != null) + " "
            + (NetworkInterface.getByIndex(loop.getIndex()) != null));
        int addresses = 0;
        for (InetAddress ignored : Collections.list(loop.getInetAddresses())) {
            addresses++;
        }
        System.out.println("loop-addrs=" + (addresses > 0) + " bindings="
            + loop.getInterfaceAddresses().size());
        int count = 0;
        boolean found = false;
        for (NetworkInterface each : Collections.list(NetworkInterface.getNetworkInterfaces())) {
            count++;
            if (each.equals(loop)) {
                found = true;
            }
        }
        System.out.println("all=" + (count > 0) + " " + found);
        byte[] hardware = loop.getHardwareAddress();
        System.out.println("hardware=" + (hardware == null ? "none" : String.valueOf(hardware.length)));
    }
}
