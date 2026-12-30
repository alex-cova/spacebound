import com.sun.net.httpserver.BasicAuthenticator;
import com.sun.net.httpserver.Filter;
import com.sun.net.httpserver.Headers;
import com.sun.net.httpserver.HttpContext;
import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpHandlers;
import com.sun.net.httpserver.HttpServer;
import com.sun.net.httpserver.SimpleFileServer;
import java.io.IOException;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Base64;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** The small web server of the module `jdk.httpserver`. */
public class WebServers {
    public static void main(String[] args) throws Exception {
        HttpServer server = HttpServer.create(new InetSocketAddress(InetAddress.getLoopbackAddress(), 0), 0);
        ExecutorService threads = Executors.newFixedThreadPool(3);
        server.setExecutor(threads);
        server.createContext("/echo", WebServers::echo);
        HttpContext secret = server.createContext("/secret", exchange -> answer(exchange, 200, "for " + exchange.getPrincipal().getUsername()));
        secret.setAuthenticator(new BasicAuthenticator("a realm") {
            @Override
            public boolean checkCredentials(String user, String password) {
                return user.equals("ana") && password.equals("a password");
            }
        });
        HttpContext filtered = server.createContext("/filtered", exchange -> answer(exchange, 200, "" + exchange.getAttribute("seen")));
        filtered.getFilters().add(Filter.beforeHandler("marks", exchange -> exchange.setAttribute("seen", exchange.getRequestURI().getQuery())));
        filtered.getFilters().add(Filter.adaptRequest("adds a header", request -> request.with("X-Added", List.of("yes"))));
        server.createContext("/fixed", HttpHandlers.of(202, Headers.of("X-Kind", "fixed"), "the same"));
        server.createContext("/fails", exchange -> {
            throw new IllegalStateException("the handler fails");
        });
        server.start();
        int port = server.getAddress().getPort();
        ask(port, "GET /echo?a=b%20c HTTP/1.1\r\nHost: x\r\nAccept: a\r\nAccept: b\r\nConnection: close\r\n\r\n");
        ask(port, "POST /echo HTTP/1.1\r\nHost: x\r\nContent-Length: 5\r\nConnection: close\r\n\r\nhello");
        ask(port, "POST /echo HTTP/1.1\r\nHost: x\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n3\r\nabc\r\n2\r\nde\r\n0\r\n\r\n");
        ask(port, "HEAD /fixed HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n");
        ask(port, "GET /fixed HTTP/1.1\r\nHost: x\r\n\r\nGET /filtered?second HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n");
        ask(port, "GET /secret HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n");
        String good = Base64.getEncoder().encodeToString("ana:a password".getBytes());
        ask(port, "GET /secret HTTP/1.1\r\nHost: x\r\nAuthorization: Basic " + good + "\r\nConnection: close\r\n\r\n");
        ask(port, "GET /nothing HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n");
        ask(port, "GET /fails HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n");
        ask(port, "nonsense\r\n\r\n");
        server.removeContext("/fixed");
        ask(port, "GET /fixed HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n");
        server.stop(0);
        threads.shutdown();
        files();
    }

    private static void echo(HttpExchange exchange) throws IOException {
        byte[] body = exchange.getRequestBody().readAllBytes();
        exchange.getResponseHeaders().add("X-Two", "1");
        exchange.getResponseHeaders().add("X-Two", "2");
        answer(exchange, 200, exchange.getRequestMethod() + " " + exchange.getRequestURI().getQuery() + " "
            + exchange.getRequestHeaders().get("accept") + " " + exchange.getProtocol() + " " + new String(body));
    }

    private static void answer(HttpExchange exchange, int status, String text) throws IOException {
        byte[] bytes = text.getBytes();
        exchange.sendResponseHeaders(status, bytes.length);
        try (var out = exchange.getResponseBody()) {
            out.write(bytes);
        }
    }

    private static void ask(int port, String request) throws IOException {
        System.out.println("> " + request.lines().findFirst().orElse(""));
        try (Socket socket = new Socket(InetAddress.getLoopbackAddress(), port)) {
            socket.setSoTimeout(20000);
            socket.getOutputStream().write(request.getBytes());
            String text = new String(socket.getInputStream().readAllBytes());
            text.lines().filter(line -> !line.startsWith("Date:") && !line.startsWith("Last-modified:")).forEach(System.out::println);
        } catch (IOException e) {
            System.out.println(e.getClass().getName());
        }
    }

    private static void files() throws IOException {
        Path root = Files.createTempDirectory("served").toRealPath();
        Files.writeString(root.resolve("a.txt"), "a file\n");
        Files.createDirectory(root.resolve("inside"));
        Files.writeString(root.resolve("inside/index.html"), "<p>inside</p>\n");
        HttpServer server = SimpleFileServer.createFileServer(new InetSocketAddress(InetAddress.getLoopbackAddress(), 0), root,
            SimpleFileServer.OutputLevel.NONE);
        server.start();
        int port = server.getAddress().getPort();
        for (String path : new String[] {"/", "/a.txt", "/inside/", "/inside", "/missing", "/../a.txt"}) {
            ask(port, "GET " + path + " HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n");
        }
        server.stop(0);
        for (String name : new String[] {"a.txt", "inside/index.html", "inside", ""}) Files.delete(root.resolve(name));
    }
}
