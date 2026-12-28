import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.net.CookieManager;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpHeaders;
import java.net.http.HttpRequest;
import java.net.http.HttpRequest.BodyPublishers;
import java.net.http.HttpResponse;
import java.net.http.HttpResponse.BodyHandlers;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Duration;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.Callable;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.TimeUnit;
import java.util.stream.Collectors;

/** The HTTP client of java.net.http, with a server of its own. */
public class HttpClients {
    /** Answers one request after the other on each connection. */
    static void serve(Socket connection) {
        try (connection) {
            BufferedReader in = new BufferedReader(new InputStreamReader(connection.getInputStream(), StandardCharsets.UTF_8));
            for (String line; (line = in.readLine()) != null; ) {
                String[] request = line.split(" ");
                int length = 0;
                boolean chunked = false;
                String cookie = "";
                for (String header; !(header = in.readLine()).isEmpty(); ) {
                    String lower = header.toLowerCase();
                    if (lower.startsWith("content-length:")) length = Integer.parseInt(header.substring(15).trim());
                    if (lower.startsWith("transfer-encoding:")) chunked = true;
                    if (lower.startsWith("cookie:")) cookie = " " + header.substring(7).trim();
                }
                StringBuilder body = new StringBuilder();
                if (chunked) {
                    for (int size; (size = Integer.parseInt(in.readLine(), 16)) > 0; in.readLine()) {
                        for (int i = 0; i < size; i++) body.append((char) in.read());
                    }
                    in.readLine();
                } else {
                    for (int i = 0; i < length; i++) body.append((char) in.read());
                }
                answer(connection, request[0], request[1], body + cookie);
            }
        } catch (IOException e) {
            // The client closed the connection.
        }
    }

    static void answer(Socket connection, String method, String path, String body) throws IOException {
        String text = method + " " + path + " " + body;
        String head = switch (path) {
            case "/moved" -> "HTTP/1.1 302 Found\r\nLocation: /target\r\nContent-Length: 0\r\n\r\n";
            case "/missing" -> "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n";
            case "/cookie" -> "HTTP/1.1 200 OK\r\nSet-Cookie: name=value; Path=/\r\nContent-Length: " + text.length() + "\r\n\r\n" + text;
            case "/chunks" -> "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nfirst\r\n7\r\n\nsecond\r\n0\r\n\r\n";
            case "/broken" -> "HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\nshort";
            case "/slow" -> null;
            default -> "HTTP/1.1 200 OK\r\nX-Two: a\r\nX-Two: b\r\nContent-Length: " + text.length() + "\r\n\r\n" + (method.equals("HEAD") ? "" : text);
        };
        if (head == null) return;
        connection.getOutputStream().write(head.getBytes(StandardCharsets.UTF_8));
        if (path.equals("/broken")) throw new IOException("closes the connection");
    }

    static void show(String name, Callable<?> task) {
        try {
            System.out.println(name + ": " + task.call());
        } catch (ExecutionException e) {
            System.out.println(name + ": later " + e.getCause().getClass().getName());
        } catch (Exception e) {
            System.out.println(name + ": " + e.getClass().getName() + " " + e.getMessage());
        }
    }

    public static void main(String[] args) throws Exception {
        ServerSocket server = new ServerSocket(0, 50, InetAddress.getLoopbackAddress());
        Thread accepting = new Thread(() -> {
            while (true) {
                try {
                    Socket connection = server.accept();
                    Thread thread = new Thread(() -> serve(connection));
                    thread.setDaemon(true);
                    thread.start();
                } catch (IOException e) {
                    return;
                }
            }
        });
        accepting.setDaemon(true);
        accepting.start();
        String base = "http://127.0.0.1:" + server.getLocalPort();
        HttpClient client = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(20)).followRedirects(HttpClient.Redirect.NORMAL)
                .cookieHandler(new CookieManager()).build();

        show("get", () -> {
            HttpResponse<String> response = client.send(
                    HttpRequest.newBuilder(URI.create(base + "/a?b=c")).header("Accept", "text/plain").build(), BodyHandlers.ofString());
            HttpHeaders headers = response.headers();
            return response.statusCode() + " " + response.version() + " " + response.body() + " " + headers.allValues("x-two")
                    + headers.firstValueAsLong("content-length") + " " + response.previousResponse();
        });
        show("post", () -> client.send(HttpRequest.newBuilder(URI.create(base + "/post")).POST(BodyPublishers.ofString("text")).build(),
                BodyHandlers.ofString()).body());
        show("put in parts", () -> client.send(HttpRequest.newBuilder(URI.create(base + "/put"))
                .PUT(BodyPublishers.fromPublisher(BodyPublishers.ofByteArrays(List.of("one".getBytes(), "two".getBytes())))).build(),
                BodyHandlers.ofString()).body());
        show("head", () -> {
            HttpResponse<Void> response = client.send(HttpRequest.newBuilder(URI.create(base + "/head"))
                    .method("HEAD", BodyPublishers.noBody()).build(), BodyHandlers.discarding());
            return response.statusCode() + " " + response.body() + " " + response.request().method();
        });
        show("moved", () -> {
            HttpResponse<String> response = client.send(HttpRequest.newBuilder(URI.create(base + "/moved")).build(), BodyHandlers.ofString());
            return response.body() + " " + response.uri().getPath() + " " + response.previousResponse().get().statusCode();
        });
        show("missing", () -> client.send(HttpRequest.newBuilder(URI.create(base + "/missing")).build(), BodyHandlers.ofString()).statusCode());
        show("lines", () -> client.send(HttpRequest.newBuilder(URI.create(base + "/chunks")).build(), BodyHandlers.ofLines()).body()
                .collect(Collectors.toList()));
        show("stream", () -> {
            try (var in = client.send(HttpRequest.newBuilder(URI.create(base + "/chunks")).build(), BodyHandlers.ofInputStream()).body()) {
                return new String(in.readAllBytes(), StandardCharsets.UTF_8).length();
            }
        });
        show("file", () -> {
            Path file = Files.createTempFile("http", null);
            try {
                client.send(HttpRequest.newBuilder(URI.create(base + "/file")).build(), BodyHandlers.ofFile(file));
                return Files.readString(file);
            } finally {
                Files.delete(file);
            }
        });
        show("cookie", () -> client.send(HttpRequest.newBuilder(URI.create(base + "/cookie")).build(), BodyHandlers.ofString()).body());
        show("cookie again", () -> client.send(HttpRequest.newBuilder(URI.create(base + "/again")).build(), BodyHandlers.ofString()).body());
        show("many", () -> {
            List<CompletableFuture<String>> answers = new ArrayList<>();
            for (int i = 0; i < 20; i++) {
                answers.add(client.sendAsync(HttpRequest.newBuilder(URI.create(base + "/" + i)).build(), BodyHandlers.ofString())
                        .thenApply(response -> response.body().split(" ")[1]));
            }
            StringBuilder all = new StringBuilder();
            for (CompletableFuture<String> answer : answers) all.append(answer.get(60, TimeUnit.SECONDS));
            return all;
        });
        show("large", () -> client.send(HttpRequest.newBuilder(URI.create(base + "/large")).POST(BodyPublishers.ofString("x".repeat(300_000)))
                .build(), BodyHandlers.ofString()).body().length());

        show("too slow", () -> client.send(HttpRequest.newBuilder(URI.create(base + "/slow")).timeout(Duration.ofMillis(200)).build(),
                BodyHandlers.ofString()));
        show("broken", () -> client.send(HttpRequest.newBuilder(URI.create(base + "/broken")).build(), BodyHandlers.ofString()));
        show("later", () -> client.sendAsync(HttpRequest.newBuilder(URI.create(base + "/broken")).build(), BodyHandlers.ofString()).get());
        server.close();
        show("refused", () -> client.send(HttpRequest.newBuilder(URI.create("http://127.0.0.1:1/")).build(), BodyHandlers.ofString()));
        show("wrong header", () -> HttpRequest.newBuilder(URI.create(base)).header("Host", "x"));
        show("wrong scheme", () -> HttpRequest.newBuilder(URI.create("ftp://x/")));
        System.out.println(client.version() + " " + client.followRedirects() + " " + client.connectTimeout().get() + " " + client.authenticator());
    }
}
