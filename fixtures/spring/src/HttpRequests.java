import java.io.BufferedInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.io.OutputStreamWriter;
import java.io.Writer;
import java.net.Authenticator;
import java.net.HttpURLConnection;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.PasswordAuthentication;
import java.net.Proxy;
import java.net.ServerSocket;
import java.net.Socket;
import java.net.URL;
import java.net.URLConnection;
import java.nio.charset.StandardCharsets;
import java.util.Map;
import java.util.TreeMap;

/** Requests to a small server in the same program. */
public class HttpRequests {
    /** Answers with what it got. The number is that of the connection. */
    static class Server {
        final ServerSocket socket;
        int connections;

        Server() throws IOException {
            socket = new ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"));
            daemon(() -> {
                while (true) {
                    Socket client = socket.accept();
                    int number = ++connections;
                    daemon(() -> answer(client, number));
                }
            });
        }

        interface Work {
            void run() throws Exception;
        }

        static void daemon(Work work) {
            Thread thread = new Thread(() -> {
                try {
                    work.run();
                } catch (Exception e) {
                    // The other end is gone.
                }
            });
            thread.setDaemon(true);
            thread.start();
        }

        static String line(InputStream in) throws IOException {
            StringBuilder line = new StringBuilder();
            int next;
            while ((next = in.read()) >= 0 && next != '\n') if (next != '\r') line.append((char) next);
            return next < 0 && line.length() == 0 ? null : line.toString();
        }

        static void body(InputStream in, int length, StringBuilder body) throws IOException {
            for (int i = 0; i < length; i++) body.append((char) in.read());
        }

        static void answer(Socket client, int number) throws Exception {
            InputStream in = new BufferedInputStream(client.getInputStream());
            OutputStream out = client.getOutputStream();
            String first;
            while ((first = line(in)) != null) {
                Map<String, String> headers = new TreeMap<>();
                String header;
                while (!(header = line(in)).isEmpty()) {
                    int colon = header.indexOf(':');
                    headers.put(header.substring(0, colon).toLowerCase(), header.substring(colon + 1).trim());
                }
                StringBuilder body = new StringBuilder();
                if (headers.containsKey("content-length")) {
                    body(in, Integer.parseInt(headers.get("content-length")), body);
                }
                if ("chunked".equals(headers.get("transfer-encoding"))) {
                    int size;
                    while ((size = Integer.parseInt(line(in), 16)) > 0) {
                        body(in, size, body);
                        body.append('/');
                        line(in);
                    }
                    line(in);
                }
                headers.remove("user-agent");
                headers.remove("host");
                String[] request = first.split(" ");
                String path = request[1];
                String text = "#" + number + " " + request[0] + " " + path + " " + headers + " " + body;
                String status = "200 OK";
                String extra = "";
                if (path.equals("/moved")) {
                    status = "302 Found";
                    extra = "Location: /target\r\n";
                } else if (path.equals("/loop")) {
                    status = "302 Found";
                    extra = "Location: /loop\r\n";
                } else if (path.equals("/secret") && !headers.containsKey("authorization")) {
                    status = "401 Unauthorized";
                    extra = "WWW-Authenticate: Basic realm=\"here\"\r\n";
                    text = "who?";
                } else if (path.equals("/bad")) {
                    status = "500 Oops";
                } else if (path.equals("/slow")) {
                    Thread.sleep(500);
                } else if (path.equals("/headers")) {
                    extra = "Date: Fri, 25 Dec 2026 21:07:00 GMT\r\nLast-Modified: Thu, 24 Dec 2026 10:00:00 GMT\r\n"
                        + "Expires: 0\r\nX-Two: a\r\nX-Two: b\r\nX-Number: 17\r\n";
                }
                byte[] data = text.getBytes(StandardCharsets.UTF_8);
                boolean chunked = path.equals("/chunks");
                extra += chunked ? "Transfer-Encoding: chunked\r\n" : "Content-Length: " + data.length + "\r\n";
                out.write(("HTTP/1.1 " + status + "\r\nContent-Type: text/plain; charset=utf-8\r\n" + extra + "\r\n").getBytes());
                if (chunked) {
                    for (byte b : data) out.write(("1\r\n" + (char) b + "\r\n").getBytes());
                    out.write("0\r\n\r\n".getBytes());
                } else if (!request[0].equals("HEAD")) {
                    out.write(data);
                }
            }
        }
    }

    interface Request {
        String run(HttpURLConnection connection) throws Exception;
    }

    static String base;

    static void step(String path, Request request) {
        try {
            System.out.println(path + ": " + request.run((HttpURLConnection) new URL(base + path).openConnection()));
        } catch (Exception e) {
            System.out.println(path + ": " + e.toString().replace(base, "") + " " + (e.getCause() != null));
        }
    }

    static String text(InputStream in) throws IOException {
        return in == null ? null : new String(in.readAllBytes(), StandardCharsets.UTF_8);
    }

    static String text(HttpURLConnection connection) throws IOException {
        return connection.getResponseCode() + " " + text(connection.getInputStream());
    }

    public static void main(String[] args) throws Exception {
        Server server = new Server();
        base = "http://127.0.0.1:" + server.socket.getLocalPort();
        try (InputStream in = new URL(base + "/stream?a=1&b=%20").openStream()) {
            System.out.println(text(in));
        }
        step("/again", HttpRequests::text);
        step("/chunks", HttpRequests::text);
        step("/post", c -> {
            c.setDoOutput(true);
            try (Writer out = new OutputStreamWriter(c.getOutputStream(), StandardCharsets.UTF_8)) {
                out.write("name=value");
            }
            return text(c);
        });
        step("/put", c -> {
            c.setRequestMethod("PUT");
            c.setDoOutput(true);
            c.setFixedLengthStreamingMode(4);
            c.setRequestProperty("Content-Type", "x/y");
            c.getOutputStream().write("data".getBytes());
            return text(c);
        });
        step("/pieces", c -> {
            c.setRequestMethod("POST");
            c.setDoOutput(true);
            c.setChunkedStreamingMode(16);
            c.addRequestProperty("X-A", "1");
            OutputStream out = c.getOutputStream();
            out.write("a text that is longer than a piece".getBytes());
            out.close();
            return text(c);
        });
        step("/delete", c -> {
            c.setRequestMethod("DELETE");
            return text(c);
        });
        step("/head", c -> {
            c.setRequestMethod("HEAD");
            return text(c) + "|" + (c.getContentLength() > 0);
        });
        step("/moved", c -> text(c) + c.getURL().getPath());
        step("/moved", c -> {
            c.setInstanceFollowRedirects(false);
            return c.getResponseCode() + " " + c.getHeaderField("Location");
        });
        step("/loop", HttpRequests::text);
        step("/bad", c -> text(c.getInputStream()));
        step("/bad", c -> c.getResponseCode() + " " + c.getResponseMessage() + " " + text(c.getErrorStream()));
        step("/headers", c -> {
            c.setIfModifiedSince(86_400_000L * 365);
            StringBuilder all = new StringBuilder(text(c) + " " + c.getHeaderFields().get("X-Two") + " " + c.getDate()
                + " " + c.getLastModified() + " " + c.getExpiration() + " " + c.getHeaderFieldInt("X-Number", 3) + " "
                + c.getContentType() + " " + c.getContentEncoding() + " ");
            for (int i = 0; c.getHeaderField(i) != null; i++) {
                if (!"Content-Length".equals(c.getHeaderFieldKey(i))) all.append(c.getHeaderFieldKey(i)).append(';');
            }
            return all.toString();
        });
        step("/secret", c -> c.getResponseCode() + " " + text(c.getErrorStream()));
        Authenticator.setDefault(new Authenticator() {
            @Override
            protected PasswordAuthentication getPasswordAuthentication() {
                System.out.print("(" + getRequestingPrompt() + " " + getRequestingScheme() + ") ");
                return new PasswordAuthentication("me", "pw".toCharArray());
            }
        });
        step("/secret", HttpRequests::text);
        step("/slow", c -> {
            c.setReadTimeout(100);
            return text(c);
        });
        step("/method", c -> {
            c.setRequestMethod("FETCH");
            return "";
        });
        step("/connected", c -> {
            c.connect();
            c.setDoInput(true);
            return "";
        });
        step("/disconnect", c -> {
            c.connect();
            c.disconnect();
            return "done";
        });

        Proxy proxy = new Proxy(Proxy.Type.HTTP, new InetSocketAddress("127.0.0.1", server.socket.getLocalPort()));
        URLConnection through = new URL("http://example.invalid/through?p").openConnection(proxy);
        System.out.println(text(through.getInputStream()) + ((HttpURLConnection) through).usingProxy());
        ServerSocket closed = new ServerSocket(0);
        closed.close();
        base = "http://127.0.0.1:" + closed.getLocalPort();
        step("/refused", HttpRequests::text);
        base = "http://nope.invalid";
        step("/unknown", HttpRequests::text);
    }
}
