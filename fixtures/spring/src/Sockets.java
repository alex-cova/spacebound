import java.io.IOException;
import java.io.InputStream;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.ProxySelector;
import java.net.ServerSocket;
import java.net.Socket;
import java.net.StandardSocketOptions;
import java.net.URI;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.concurrent.Callable;
import java.util.concurrent.atomic.AtomicInteger;

/** Connections, and what happens when they break. */
public class Sockets {
    static void step(String name, Callable<Object> step) {
        try {
            System.out.println(name + ": " + step.call());
        } catch (Exception e) {
            System.out.println(name + ": " + e);
        }
    }

    static void later(Callable<Object> action) {
        new Thread(() -> {
            try {
                Thread.sleep(100);
                action.call();
            } catch (Exception e) {
                System.out.println("later " + e);
            }
        }).start();
    }

    /** A big text goes to a thread for each connection and back. */
    static int echo(ServerSocket server) throws Exception {
        byte[] data = new byte[300_000];
        for (int i = 0; i < data.length; i++) data[i] = (byte) (i * 31);
        AtomicInteger same = new AtomicInteger();
        List<Thread> threads = new ArrayList<>();
        for (int i = 0; i < 12; i++) {
            threads.add(new Thread(() -> {
                try (Socket socket = server.accept()) {
                    socket.getOutputStream().write(socket.getInputStream().readAllBytes());
                } catch (IOException e) {
                    System.out.println("server " + e);
                }
            }));
            threads.add(new Thread(() -> {
                try (Socket socket = new Socket(server.getInetAddress(), server.getLocalPort())) {
                    later(() -> null);
                    socket.getOutputStream().write(data);
                    socket.shutdownOutput();
                    if (Arrays.equals(socket.getInputStream().readAllBytes(), data)) same.incrementAndGet();
                } catch (IOException e) {
                    System.out.println("client " + e);
                }
            }));
        }
        for (Thread thread : threads) thread.start();
        for (Thread thread : threads) thread.join();
        return same.get();
    }

    public static void main(String[] args) throws Exception {
        InetAddress local = InetAddress.getByName("127.0.0.1");
        try (ServerSocket server = new ServerSocket(0, 50, local)) {
            int port = server.getLocalPort();
            step("server", () -> server.getInetAddress() + " " + server.isBound() + " " + (port > 0));
            step("echo", () -> echo(server));

            Socket client = new Socket();
            client.connect(new InetSocketAddress(local, port), 2000);
            Socket other = server.accept();
            step("ends", () -> (client.getLocalPort() == other.getPort()) + " " + (client.getPort() == port) + " "
                + client.getRemoteSocketAddress().equals(server.getLocalSocketAddress()) + " " + other.getInetAddress());
            step("options", () -> {
                client.setTcpNoDelay(true);
                client.setKeepAlive(true);
                client.setTrafficClass(16);
                client.setReceiveBufferSize(20_000);
                client.setSoLinger(true, 3);
                return client.getTcpNoDelay() + " " + client.getKeepAlive() + " " + client.getTrafficClass() + " "
                    + client.getOption(StandardSocketOptions.TCP_NODELAY) + " " + client.getOOBInline() + " "
                    + (client.getSendBufferSize() > 0) + " " + client.getSoLinger();
            });
            step("parts", () -> {
                other.getOutputStream().write(new byte[] {1, 2, 3, -4});
                InputStream in = client.getInputStream();
                int first = in.read();
                int waiting = in.available();
                byte[] rest = new byte[9];
                int count = in.read(rest, 2, 7);
                return first + " " + waiting + " " + count + " " + Arrays.toString(rest);
            });
            step("nothing comes", () -> {
                client.setSoTimeout(30);
                return client.getInputStream().read();
            });
            step("closed while reading", () -> {
                client.setSoTimeout(0);
                client.setSoLinger(false, 0);
                later(() -> {
                    client.close();
                    return null;
                });
                return client.getInputStream().read();
            });
            step("end of the stream", () -> other.getInputStream().read());
            step("closed", () -> client.isClosed() + " " + client.isConnected() + " " + other.isClosed());
            step("closed before use", () -> client.getInputStream());
            other.close();

            step("reset", () -> {
                Socket broken = new Socket(local, port);
                Socket end = server.accept();
                end.setSoLinger(true, 0);
                end.close();
                Thread.sleep(50);
                return broken.getInputStream().read();
            });
            step("in use", () -> new ServerSocket(port, 5, local));
            step("nobody connects", () -> {
                server.setSoTimeout(30);
                return server.accept();
            });
        }
        ServerSocket waiting = new ServerSocket(0);
        int unused = waiting.getLocalPort();
        step("closed while waiting", () -> {
            later(() -> {
                waiting.close();
                return null;
            });
            return waiting.accept();
        });
        step("refused", () -> new Socket("127.0.0.1", unused));
        step("unknown", () -> new Socket("nope.invalid", 80));
        step("port", () -> new Socket("127.0.0.1", 99_999));

        step("direct", () -> ProxySelector.getDefault().select(URI.create("http://example.com/")));
        System.setProperty("http.proxyHost", "127.0.0.1");
        System.setProperty("http.proxyPort", "81");
        System.setProperty("http.nonProxyHosts", "*.local");
        step("proxy", () -> ProxySelector.getDefault().select(URI.create("http://example.com/")) + " "
            + ProxySelector.getDefault().select(URI.create("http://a.local/")));
    }
}
