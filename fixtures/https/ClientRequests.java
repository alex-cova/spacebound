import java.io.IOException;
import java.net.InetSocketAddress;
import java.net.ProxySelector;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpClient.Redirect;
import java.net.http.HttpClient.Version;
import java.net.http.HttpRequest;
import java.net.http.HttpRequest.BodyPublishers;
import java.net.http.HttpResponse;
import java.net.http.HttpResponse.BodyHandlers;
import java.nio.ByteBuffer;
import java.nio.channels.SocketChannel;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.cert.CertificateException;
import java.security.cert.X509Certificate;
import java.time.Duration;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.CompletionException;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLEngine;
import javax.net.ssl.SSLEngineResult;
import javax.net.ssl.SSLEngineResult.HandshakeStatus;
import javax.net.ssl.SSLException;
import javax.net.ssl.SSLParameters;
import javax.net.ssl.SSLSession;
import javax.net.ssl.TrustManager;
import javax.net.ssl.X509TrustManager;

/** Requests with java.net.http and with an SSLEngine to the servers of Server.java. The argument is the file with their ports. */
public class ClientRequests {
    static final Map<String, Integer> PORTS = new HashMap<>();

    public static void main(String[] args) throws Exception {
        for (String line : Files.readAllLines(Path.of(args[0]))) {
            int equals = line.indexOf('=');
            PORTS.put(line.substring(0, equals), Integer.parseInt(line.substring(equals + 1)));
        }
        HttpClient client = HttpClient.newBuilder().followRedirects(Redirect.NORMAL).build();
        requests(client);
        second(client);
        failures(client);
        contexts();
        engine();
        states();
    }

    static HttpRequest.Builder to(String server, String path) {
        return HttpRequest.newBuilder(URI.create("https://localhost:" + PORTS.get(server) + path))
                .timeout(Duration.ofSeconds(30));
    }

    static void show(String what, HttpResponse<String> response) {
        System.out.println(what + ": " + response.statusCode() + " " + response.version() + " "
                + response.headers().firstValue("X-Method").orElse("-") + " " + response.body() + " "
                + response.sslSession().map(session -> protocol(session) + " " + session.getPeerHost()).orElse("-"));
    }

    /** The library of macOS has no TLS 1.3. */
    static boolean protocol(SSLSession session) {
        return session.getProtocol().equals("TLSv1.2") || session.getProtocol().equals("TLSv1.3");
    }

    static void requests(HttpClient client) throws Exception {
        show("get", client.send(to("trusted", "/hello").build(), BodyHandlers.ofString()));
        show("post", client.send(to("trusted", "/echo").POST(BodyPublishers.ofString("some text")).build(), BodyHandlers.ofString()));
        show("missing", client.send(to("trusted", "/missing").build(), BodyHandlers.ofString()));
        show("moved", client.send(to("trusted", "/moved").build(), BodyHandlers.ofString()));
        show("old", client.send(to("old", "/hello").build(), BodyHandlers.ofString()));
        show("chunked", client.send(to("trusted", "/chunked").build(), BodyHandlers.ofString()));
        byte[] large = client.send(to("trusted", "/large").build(), BodyHandlers.ofByteArray()).body();
        System.out.println("large: " + large.length + " " + Arrays.hashCode(large));
        byte[] back = client.send(to("trusted", "/echo").PUT(BodyPublishers.ofByteArray(large)).build(),
                BodyHandlers.ofByteArray()).body();
        System.out.println("echo: " + Arrays.equals(large, back));
        String first = client.send(to("trusted", "/port").build(), BodyHandlers.ofString()).body();
        String next = client.send(to("trusted", "/port").build(), BodyHandlers.ofString()).body();
        System.out.println("same connection: " + first.equals(next));
        List<CompletableFuture<Integer>> answers = new ArrayList<>();
        for (int i = 0; i < 8; i++) {
            HttpRequest request = to("trusted", "/echo").POST(BodyPublishers.ofString("x".repeat(i * 1000))).build();
            answers.add(client.sendAsync(request, BodyHandlers.ofString()).thenApply(response -> response.body().length()));
        }
        int total = 0;
        for (CompletableFuture<Integer> answer : answers) total += answer.get();
        System.out.println("at the same time: " + total);
    }

    static void second(HttpClient client) throws Exception {
        show("second", client.send(to("second", "/").build(), BodyHandlers.ofString()));
        show("second post", client.send(to("second", "/").POST(BodyPublishers.ofString("some text")).build(), BodyHandlers.ofString()));
        String text = "0123456789".repeat(5000);
        String back = client.send(to("second", "/").POST(BodyPublishers.ofString(text)).build(), BodyHandlers.ofString()).body();
        System.out.println("second large: " + text.equals(back));
        List<CompletableFuture<HttpResponse<String>>> answers = new ArrayList<>();
        for (int i = 0; i < 8; i++) {
            answers.add(client.sendAsync(to("second", "/").POST(BodyPublishers.ofString("number " + i)).build(), BodyHandlers.ofString()));
        }
        for (CompletableFuture<HttpResponse<String>> answer : answers) System.out.println(answer.get().body());
        show("first version", client.send(to("trusted", "/hello").version(Version.HTTP_1_1).build(), BodyHandlers.ofString()));
    }

    /** Newer versions of the JDK put the name of an alert before the message. */
    static void failed(String what, Throwable e) {
        System.out.println(what + ": " + e.toString().replaceFirst(": \\([a-z_]+\\) ", ": ") + (e.getCause() == null ? "" : " with a cause"));
    }

    static void failures(HttpClient client) {
        for (String server : new String[] {"other", "expired", "untrusted", "plain", "closing"}) {
            try {
                show(server, client.send(to(server, "/hello").build(), BodyHandlers.ofString()));
            } catch (IOException | InterruptedException e) {
                failed(server, e);
            }
        }
        try {
            client.sendAsync(to("untrusted", "/hello").build(), BodyHandlers.ofString()).join();
        } catch (CompletionException e) {
            System.out.println("async: " + e.getCause().getClass().getName());
        }
        try {
            client.send(to("silent", "/").timeout(Duration.ofMillis(300)).build(), BodyHandlers.ofString());
        } catch (IOException | InterruptedException e) {
            System.out.println("silent: " + e.getClass().getName());
        }
    }

    static class Everyone implements X509TrustManager {
        int asked;

        @Override
        public void checkClientTrusted(X509Certificate[] chain, String type) {}

        @Override
        public synchronized void checkServerTrusted(X509Certificate[] chain, String type) throws CertificateException {
            asked++;
            if (chain[0].getSubjectX500Principal().getName().contains("nobody")) throw new CertificateException("nobody");
        }

        @Override
        public X509Certificate[] getAcceptedIssuers() {
            return new X509Certificate[0];
        }
    }

    static void contexts() throws Exception {
        Everyone everyone = new Everyone();
        SSLContext context = SSLContext.getInstance("TLS");
        context.init(null, new TrustManager[] {everyone}, null);
        HttpClient client = HttpClient.newBuilder().sslContext(context).build();
        show("own manager", client.send(to("untrusted", "/hello").build(), BodyHandlers.ofString()));
        System.out.println("asked " + (everyone.asked > 0));
        HttpClient old = HttpClient.newBuilder().sslParameters(new SSLParameters(null, new String[] {"TLSv1.2"})).build();
        System.out.println(old.send(to("trusted", "/hello").build(), BodyHandlers.ofString()).sslSession().get().getProtocol());
        HttpClient tunnel = HttpClient.newBuilder()
                .proxy(ProxySelector.of(new InetSocketAddress("127.0.0.1", PORTS.get("proxy")))).build();
        show("proxy", tunnel.send(to("trusted", "/hello").build(), BodyHandlers.ofString()));
    }

    /** One request without any help. Prints each change of the status, but not the number of steps, which can differ. */
    static void engine() throws Exception {
        for (String server : new String[] {"trusted", "old", "untrusted"}) {
            SSLEngine engine = SSLContext.getDefault().createSSLEngine("localhost", PORTS.get(server));
            engine.setUseClientMode(true);
            SSLParameters parameters = engine.getSSLParameters();
            parameters.setEndpointIdentificationAlgorithm("HTTPS");
            parameters.setApplicationProtocols(new String[] {"h2", "http/1.1"});
            engine.setSSLParameters(parameters);
            System.out.println(server + " " + engine.getPeerHost() + " " + engine.getUseClientMode() + " "
                    + Arrays.toString(engine.getSSLParameters().getApplicationProtocols()) + " " + engine.getApplicationProtocol());
            try (SocketChannel channel = SocketChannel.open(new InetSocketAddress("127.0.0.1", PORTS.get(server)))) {
                exchange(engine, channel);
            } catch (SSLException e) {
                failed("engine", e);
                System.out.println(engine.isInboundDone());
            }
        }
    }

    static void exchange(SSLEngine engine, SocketChannel channel) throws IOException {
        ByteBuffer in = ByteBuffer.allocate(engine.getSession().getPacketBufferSize());
        ByteBuffer out = ByteBuffer.allocateDirect(engine.getSession().getPacketBufferSize());
        ByteBuffer answer = ByteBuffer.allocate(60_000);
        ByteBuffer[] request = {
            ByteBuffer.wrap("GET /hello HTTP/1.1\r\n".getBytes()), ByteBuffer.wrap("Host: localhost\r\nConnection: close\r\n\r\n".getBytes())
        };
        engine.beginHandshake();
        boolean isFinished = false;
        while (request[1].hasRemaining()) {
            HandshakeStatus status = engine.getHandshakeStatus();
            SSLEngineResult result;
            if (status == HandshakeStatus.NEED_TASK) {
                for (Runnable task; (task = engine.getDelegatedTask()) != null;) task.run();
                continue;
            } else if (status == HandshakeStatus.NEED_UNWRAP) {
                in.flip();
                result = engine.unwrap(in, answer);
                in.compact();
                if (result.getStatus() == SSLEngineResult.Status.BUFFER_UNDERFLOW && channel.read(in) < 0) throw new IOException("ended");
            } else {
                result = engine.wrap(request, out);
                send(channel, out);
            }
            if (result.getHandshakeStatus() == HandshakeStatus.FINISHED) isFinished = true;
        }
        System.out.println("finished " + isFinished + " " + protocol(engine.getSession()) + " " + engine.getApplicationProtocol()
                + " " + (engine.getSession().getPeerCertificates().length > 0));
        while (true) {
            in.flip();
            SSLEngineResult result = engine.unwrap(in, answer);
            in.compact();
            if (result.getStatus() == SSLEngineResult.Status.CLOSED) break;
            if (result.getStatus() == SSLEngineResult.Status.BUFFER_UNDERFLOW && channel.read(in) < 0) break;
            if (engine.getHandshakeStatus() == HandshakeStatus.NEED_WRAP) {
                engine.wrap(ByteBuffer.allocate(0), out);
                send(channel, out);
            }
        }
        answer.flip();
        String text = new String(answer.array(), 0, answer.limit());
        System.out.println(text.substring(0, text.indexOf('\r')) + " " + text.endsWith("hello") + " " + engine.isInboundDone());
        engine.closeOutbound();
        while (!engine.isOutboundDone()) {
            engine.wrap(ByteBuffer.allocate(0), out);
            send(channel, out);
        }
        System.out.println(engine.getHandshakeStatus() + " " + engine.wrap(ByteBuffer.allocate(1), out).getStatus());
    }

    static void send(SocketChannel channel, ByteBuffer out) throws IOException {
        out.flip();
        while (out.hasRemaining()) channel.write(out);
        out.clear();
    }

    static void states() throws Exception {
        SSLEngine engine = SSLContext.getDefault().createSSLEngine();
        engine.setUseClientMode(true);
        System.out.println(engine.getPeerHost() + " " + engine.getPeerPort() + " " + engine.getHandshakeStatus() + " "
                + engine.getSession().getProtocol() + " " + engine.getHandshakeSession());
        System.out.println(engine.wrap(ByteBuffer.allocate(0), ByteBuffer.allocate(10)).getStatus());
        SSLEngineResult first = engine.wrap(ByteBuffer.allocate(5), ByteBuffer.allocate(20_000));
        System.out.println(first.getStatus() + " " + first.getHandshakeStatus() + " " + first.bytesConsumed() + " " + (first.bytesProduced() > 100));
        SSLEngineResult nothing = engine.unwrap(ByteBuffer.allocate(0), ByteBuffer.allocate(20_000));
        System.out.println(nothing.getStatus() + " " + nothing.getHandshakeStatus());
        try {
            engine.unwrap(ByteBuffer.wrap("HTTP/1.1 400 Bad Request\r\n\r\n".getBytes()), ByteBuffer.allocate(20_000));
        } catch (SSLException e) {
            failed("text", e);
        }
        System.out.println(engine.isInboundDone() + " " + engine.isOutboundDone());
        SSLEngine unused = SSLContext.getDefault().createSSLEngine("example.com", 443);
        unused.setUseClientMode(true);
        unused.closeOutbound();
        System.out.println(unused.isInboundDone() + " " + unused.isOutboundDone() + " " + unused.getHandshakeStatus() + " "
                + unused.wrap(ByteBuffer.allocate(0), ByteBuffer.allocate(20_000)).getStatus());
    }
}
