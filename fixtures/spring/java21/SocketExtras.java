import com.sun.security.auth.module.UnixSystem;
import java.net.*;
import java.nio.channels.*;
import java.nio.file.*;
import java.util.*;
import java.util.stream.*;
import jdk.net.*;

/** Socket options of the system, and who the user is. */
public class SocketExtras {
    static String names(Set<SocketOption<?>> all) {
        return all.stream().map(SocketOption::name).sorted().collect(Collectors.joining(","));
    }

    public static void main(String[] args) throws Exception {
        try (var server = new ServerSocket(0); var socket = new Socket(InetAddress.getLoopbackAddress(), server.getLocalPort());
                var datagram = new DatagramSocket(); var channel = SocketChannel.open(); var packets = DatagramChannel.open(StandardProtocolFamily.INET)) {
            System.out.println(names(server.supportedOptions()));
            System.out.println(names(socket.supportedOptions()));
            System.out.println(names(datagram.supportedOptions()));
            System.out.println(names(channel.supportedOptions()));
            socket.setOption(ExtendedSocketOptions.TCP_KEEPIDLE, 120);
            socket.setOption(ExtendedSocketOptions.TCP_KEEPINTERVAL, 7);
            socket.setOption(ExtendedSocketOptions.TCP_KEEPCOUNT, 4);
            System.out.println(socket.getOption(ExtendedSocketOptions.TCP_KEEPIDLE) + " " + socket.getOption(ExtendedSocketOptions.TCP_KEEPINTERVAL)
                    + " " + socket.getOption(ExtendedSocketOptions.TCP_KEEPCOUNT));
            if (socket.supportedOptions().contains(ExtendedSocketOptions.TCP_QUICKACK)) {
                socket.setOption(ExtendedSocketOptions.TCP_QUICKACK, true);
                System.out.println(socket.getOption(ExtendedSocketOptions.TCP_QUICKACK));
            }
            try {
                socket.setOption(ExtendedSocketOptions.TCP_KEEPIDLE, -1);
            } catch (Exception e) {
                System.out.println(e);
            }
            for (var each : List.of(true, false)) {
                datagram.setOption(ExtendedSocketOptions.IP_DONTFRAGMENT, each);
                packets.setOption(ExtendedSocketOptions.IP_DONTFRAGMENT, each);
                System.out.println(datagram.getOption(ExtendedSocketOptions.IP_DONTFRAGMENT) + " " + packets.getOption(ExtendedSocketOptions.IP_DONTFRAGMENT));
            }
            try {
                socket.setOption(ExtendedSocketOptions.IP_DONTFRAGMENT, true);
            } catch (UnsupportedOperationException e) {
                System.out.println(e.getMessage());
            }
        }
        var path = Files.createTempDirectory("peer").resolve("s");
        var address = UnixDomainSocketAddress.of(path);
        try (var server = ServerSocketChannel.open(StandardProtocolFamily.UNIX)) {
            server.bind(address);
            try (var client = SocketChannel.open(address); var other = server.accept()) {
                System.out.println(names(client.supportedOptions()));
                UnixDomainPrincipal peer = other.getOption(ExtendedSocketOptions.SO_PEERCRED);
                System.out.println(peer.user().getName().equals(System.getProperty("user.name")) + " " + (peer.group() != null));
                try {
                    client.setOption(ExtendedSocketOptions.SO_PEERCRED, peer);
                } catch (Exception e) {
                    System.out.println(e);
                }
            }
            try (var lone = SocketChannel.open(StandardProtocolFamily.UNIX)) {
                System.out.println(lone.getOption(ExtendedSocketOptions.SO_PEERCRED));
            } catch (Exception e) {
                System.out.println(e);
            }
        }
        Files.delete(path);
        var user = new UnixSystem();
        System.out.println(user.getUsername().equals(System.getProperty("user.name")) + " "
                + Files.getAttribute(Files.createTempFile("mine", ""), "unix:uid").equals((int) user.getUid()) + " "
                + LongStream.of(user.getGroups()).anyMatch(g -> g == user.getGid()));
    }
}
