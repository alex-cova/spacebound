package feature.probe;

import java.io.IOException;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.Socket;

/** Alternate roots for I/O and sockets without running the full catalogue. */
public final class JdkIoProbe {
    public static void main(String[] args) throws Exception {
        socketPing();
    }

    static void socketPing() throws IOException {
        try (ServerSocket server = new ServerSocket(0)) {
            int port = server.getLocalPort();
            try (Socket client = new Socket()) {
                client.connect(new InetSocketAddress("127.0.0.1", port), 2000);
            }
            System.out.println("probe:sock ok");
        }
    }
}