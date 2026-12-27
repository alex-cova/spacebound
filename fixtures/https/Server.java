import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;
import com.sun.net.httpserver.HttpsConfigurator;
import com.sun.net.httpserver.HttpsParameters;
import com.sun.net.httpserver.HttpsServer;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.KeyStore;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.Executors;
import javax.net.ssl.KeyManagerFactory;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLParameters;

/** Servers for HttpsRequests, on the JVM. Arguments: the directory of the keys, and the file for the ports. */
public class Server {
    static final char[] PASSWORD = "password".toCharArray();

    public static void main(String[] args) throws Exception {
        Path keys = Path.of(args[0]);
        List<String> ports = new ArrayList<>();
        ports.add("trusted=" + secure(keys, "trusted"));
        ports.add("old=" + secure(keys, "trusted", "TLSv1.2"));
        ports.add("other=" + secure(keys, "other"));
        ports.add("expired=" + secure(keys, "expired"));
        ports.add("untrusted=" + secure(keys, "untrusted"));
        // A plain server that answers an unexpected TLS ClientHello with an
        // HTTP 400 at once. The JDK HTTPS client then reports the protocol
        // mismatch instead of waiting for a request line that never comes.
        ServerSocket plain = new ServerSocket(0, 50, InetAddress.getLoopbackAddress());
        start(() -> {
            while (true) {
                Socket socket = plain.accept();
                start(() -> {
                    try (Socket closing = socket) {
                        closing.getOutputStream().write(
                                "HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".getBytes());
                    } catch (IOException e) {
                        // The client went away.
                    }
                });
            }
        });
        ports.add("plain=" + plain.getLocalPort());
        ServerSocket closing = new ServerSocket(0, 50, InetAddress.getLoopbackAddress());
        start(() -> {
            while (true) {
                try (Socket socket = closing.accept()) {
                    socket.getInputStream().read(new byte[4096]);
                }
            }
        });
        ports.add("closing=" + closing.getLocalPort());
        // Accepts connections and never answers.
        ServerSocket silent = new ServerSocket(0, 50, InetAddress.getLoopbackAddress());
        ports.add("silent=" + silent.getLocalPort());
        ports.add("proxy=" + proxy());
        Path file = Path.of(args[1]);
        Path part = file.resolveSibling(file.getFileName() + ".part");
        Files.writeString(part, String.join("\n", ports) + "\n");
        Files.move(part, file);
        Thread.sleep(Long.MAX_VALUE);
    }

    static InetSocketAddress local() {
        return new InetSocketAddress(InetAddress.getLoopbackAddress(), 0);
    }

    interface Task {
        void run() throws Exception;
    }

    static void start(Task task) {
        Thread thread = new Thread(() -> {
            try {
                task.run();
            } catch (Exception e) {
                e.printStackTrace();
            }
        });
        thread.setDaemon(true);
        thread.start();
    }

    static int secure(Path keys, String name, String... protocols) throws Exception {
        KeyStore store = KeyStore.getInstance("PKCS12");
        try (InputStream in = new FileInputStream(keys.resolve(name + ".p12").toFile())) {
            store.load(in, PASSWORD);
        }
        KeyManagerFactory factory = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm());
        factory.init(store, PASSWORD);
        SSLContext context = SSLContext.getInstance("TLS");
        context.init(factory.getKeyManagers(), null, null);
        HttpsServer server = HttpsServer.create(local(), 0);
        server.setHttpsConfigurator(new HttpsConfigurator(context) {
            @Override
            public void configure(HttpsParameters parameters) {
                SSLParameters chosen = context.getDefaultSSLParameters();
                if (protocols.length > 0) chosen.setProtocols(protocols);
                parameters.setSSLParameters(chosen);
            }
        });
        serve(server);
        return server.getAddress().getPort();
    }

    static void serve(HttpServer server) {
        server.setExecutor(Executors.newCachedThreadPool(task -> {
            Thread thread = new Thread(task);
            thread.setDaemon(true);
            return thread;
        }));
        server.createContext("/", Server::answer);
        server.start();
    }

    static void answer(HttpExchange exchange) throws IOException {
        byte[] body = exchange.getRequestBody().readAllBytes();
        String path = exchange.getRequestURI().getPath();
        int status = 200;
        byte[] answer = "hello".getBytes();
        if (path.equals("/echo")) {
            answer = body;
        } else if (path.equals("/large")) {
            answer = new byte[1_000_000];
            for (int i = 0; i < answer.length; i++) answer[i] = (byte) (i * 31);
        } else if (path.equals("/moved")) {
            exchange.getResponseHeaders().set("Location", "/hello");
            status = 302;
        } else if (path.equals("/missing")) {
            status = 404;
            answer = "no such page".getBytes();
        } else if (path.equals("/port")) {
            // Tells whether two requests used the same connection.
            answer = Integer.toString(exchange.getRemoteAddress().getPort()).getBytes();
        }
        exchange.getResponseHeaders().set("X-Method", exchange.getRequestMethod());
        exchange.sendResponseHeaders(status, path.equals("/chunked") ? 0 : answer.length == 0 ? -1 : answer.length);
        exchange.getResponseBody().write(answer);
        exchange.close();
    }

    /** Passes bytes on after CONNECT. */
    static int proxy() throws IOException {
        ServerSocket server = new ServerSocket(0, 50, InetAddress.getLoopbackAddress());
        start(() -> {
            while (true) {
                Socket client = server.accept();
                start(() -> tunnel(client));
            }
        });
        return server.getLocalPort();
    }

    static void tunnel(Socket client) throws IOException {
        InputStream in = client.getInputStream();
        StringBuilder head = new StringBuilder();
        while (head.indexOf("\r\n\r\n") < 0) head.append((char) in.read());
        String target = head.toString().split(" ")[1];
        int colon = target.lastIndexOf(':');
        Socket far = new Socket(target.substring(0, colon), Integer.parseInt(target.substring(colon + 1)));
        client.getOutputStream().write("HTTP/1.1 200 Connected\r\n\r\n".getBytes());
        start(() -> copy(client, far));
        copy(far, client);
    }

    static void copy(Socket from, Socket to) {
        try {
            from.getInputStream().transferTo(to.getOutputStream());
            to.shutdownOutput();
        } catch (IOException e) {
            // One end closed.
        }
    }
}
