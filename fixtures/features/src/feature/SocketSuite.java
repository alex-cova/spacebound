package feature;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.net.SocketTimeoutException;

/** TCP loopback connect, accept, and byte exchange. */
final class SocketSuite {
    static void run() {
        try (ServerSocket server = new ServerSocket(0)) {
            server.setSoTimeout(10_000);
            int port = server.getLocalPort();
            int[] echoed = new int[1];
            Thread client =
                    new Thread(
                            () -> {
                                try (Socket s = new Socket()) {
                                    s.connect(new InetSocketAddress("127.0.0.1", port), 5000);
                                    try (OutputStream out = s.getOutputStream();
                                            InputStream in = s.getInputStream()) {
                                        out.write('!');
                                        echoed[0] = in.read();
                                    }
                                } catch (IOException e) {
                                    echoed[0] = -1;
                                }
                            });
            client.start();
            try (Socket accepted = server.accept();
                    InputStream in = accepted.getInputStream();
                    OutputStream out = accepted.getOutputStream()) {
                int b = in.read();
                out.write(b);
            }
            client.join();
            System.out.println("sock:byte " + echoed[0]);
        } catch (SocketTimeoutException e) {
            System.out.println("sock:timeout");
        } catch (IOException | InterruptedException e) {
            System.out.println("sock:err " + e.getClass().getSimpleName());
            Thread.currentThread().interrupt();
        }
    }
}