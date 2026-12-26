import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.InetSocketAddress;
import java.net.Proxy;
import java.net.Socket;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.cert.Certificate;
import java.security.cert.CertificateException;
import java.security.cert.X509Certificate;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicInteger;
import javax.net.ssl.HttpsURLConnection;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLException;
import javax.net.ssl.SSLParameters;
import javax.net.ssl.SSLSession;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.SSLSocketFactory;
import javax.net.ssl.TrustManager;
import javax.net.ssl.X509TrustManager;

/** Requests to the servers of Server.java. The argument is the file with their ports. */
public class HttpsRequests {
    static final Map<String, Integer> PORTS = new HashMap<>();

    public static void main(String[] args) throws Exception {
        for (String line : Files.readAllLines(Path.of(args[0]))) {
            int equals = line.indexOf('=');
            PORTS.put(line.substring(0, equals), Integer.parseInt(line.substring(equals + 1)));
        }
        requests();
        connections();
        certificates();
        failures();
        verifiers();
        contexts();
        sockets();
        threads();
    }

    static URL url(String server, String path) throws IOException {
        return new URL("https://localhost:" + PORTS.get(server) + path);
    }

    static byte[] all(InputStream in) throws IOException {
        try (InputStream closed = in) {
            return closed.readAllBytes();
        }
    }

    static String text(InputStream in) throws IOException {
        return new String(all(in), StandardCharsets.UTF_8);
    }

    /** Newer versions of the JDK put the name of an alert before the message. */
    static void failed(String what, Exception e) {
        System.out.println(what + ": " + e.toString().replaceFirst(": \\([a-z_]+\\) ", ": "));
    }

    static void requests() throws IOException {
        System.out.println(text(url("trusted", "/hello").openStream()));
        System.out.println(text(url("old", "/hello").openStream()));
        System.out.println(text(url("trusted", "/chunked").openStream()));
        byte[] large = all(url("trusted", "/large").openStream());
        int wrong = 0;
        for (int i = 0; i < large.length; i++) if (large[i] != (byte) (i * 31)) wrong++;
        System.out.println(large.length + " bytes, wrong: " + wrong);
        for (int size : new int[] {0, 1, 16383, 16384, 16385, 300_000}) {
            for (int kind = 0; kind < 3; kind++) {
                HttpsURLConnection connection = (HttpsURLConnection) url("trusted", "/echo").openConnection();
                connection.setDoOutput(true);
                if (kind == 1) connection.setFixedLengthStreamingMode(size);
                if (kind == 2) connection.setChunkedStreamingMode(5000);
                byte[] sent = new byte[size];
                for (int i = 0; i < size; i++) sent[i] = (byte) (i % 251);
                try (OutputStream out = connection.getOutputStream()) {
                    out.write(sent);
                }
                byte[] answer = all(connection.getInputStream());
                System.out.println(size + " " + kind + " " + connection.getHeaderField("X-Method") + " "
                    + java.util.Arrays.equals(sent, answer));
            }
        }
        HttpsURLConnection moved = (HttpsURLConnection) url("trusted", "/moved").openConnection();
        System.out.println(moved.getResponseCode() + " " + moved.getURL().getPath() + " " + text(moved.getInputStream()));
        HttpURLConnection missing = (HttpURLConnection) url("trusted", "/missing").openConnection();
        System.out.println(missing.getResponseCode() + " " + missing.getResponseMessage() + " "
            + text(missing.getErrorStream()));
        HttpURLConnection put = (HttpURLConnection) url("trusted", "/hello").openConnection();
        put.setRequestMethod("DELETE");
        System.out.println(put.getResponseCode() + " " + put.getHeaderField("X-Method"));
        Proxy proxy = new Proxy(Proxy.Type.HTTP, InetSocketAddress.createUnresolved("127.0.0.1", PORTS.get("proxy")));
        HttpsURLConnection tunneled = (HttpsURLConnection) url("trusted", "/hello").openConnection(proxy);
        System.out.println(text(tunneled.getInputStream()) + " " + tunneled.usingProxy());
    }

    static void connections() throws Exception {
        String first = text(url("trusted", "/port").openStream());
        System.out.println("same connection: " + first.equals(text(url("trusted", "/port").openStream())));
        HttpsURLConnection connection = (HttpsURLConnection) url("silent", "/").openConnection();
        connection.setReadTimeout(200);
        try {
            connection.getResponseCode();
        } catch (IOException e) {
            failed("silent", e);
        }
    }

    static void certificates() throws Exception {
        HttpsURLConnection connection = (HttpsURLConnection) url("old", "/hello").openConnection();
        try {
            connection.getCipherSuite();
        } catch (IllegalStateException e) {
            failed("too early", e);
        }
        connection.connect();
        System.out.println(connection.getCipherSuite().startsWith("TLS_ECDHE_RSA_WITH_"));
        System.out.println(connection.getPeerPrincipal());
        System.out.println(connection.getLocalPrincipal() + " " + connection.getLocalCertificates());
        for (Certificate certificate : connection.getServerCertificates()) {
            X509Certificate x509 = (X509Certificate) certificate;
            System.out.println(x509.getType() + " " + x509.getSubjectX500Principal().getName() + " from "
                + x509.getIssuerX500Principal() + " " + x509.getSigAlgName() + " " + x509.getVersion());
            System.out.println(x509.getSubjectAlternativeNames() + " " + x509.getBasicConstraints() + " "
                + x509.getExtendedKeyUsage());
            x509.checkValidity();
        }
        SSLSession session = connection.getSSLSession().get();
        System.out.println(session.getProtocol() + " " + session.getPeerHost() + " " + session.isValid());
        System.out.println(text(connection.getInputStream()));
    }

    static void failure(String what, String server) {
        try {
            System.out.println(what + ": " + text(url(server, "/hello").openStream()));
        } catch (IOException e) {
            failed(what, e);
            Throwable cause = e.getCause();
            System.out.println("  " + (cause instanceof CertificateException ? "a certificate" : cause) + " "
                + (e instanceof SSLException));
        }
    }

    static void failures() throws Exception {
        for (String server : new String[] {"other", "expired", "untrusted", "plain", "closing"}) failure(server, server);
        try {
            new URL("https://127.0.0.1:" + PORTS.get("other") + "/").openStream();
        } catch (IOException e) {
            failed("address", e);
        }
        System.out.println(text(new URL("https://127.0.0.1:" + PORTS.get("trusted") + "/hello").openStream()));
        HttpsURLConnection connection = (HttpsURLConnection) url("closing", "/").openConnection();
        connection.disconnect();
        System.out.println(connection.getErrorStream());
    }

    static void verifiers() throws Exception {
        AtomicInteger asked = new AtomicInteger();
        for (String server : new String[] {"trusted", "other"}) {
            for (boolean answer : new boolean[] {true, false}) {
                HttpsURLConnection connection = (HttpsURLConnection) url(server, "/hello").openConnection();
                connection.setRequestProperty("Connection", "close");
                connection.setHostnameVerifier((host, session) -> {
                    asked.incrementAndGet();
                    System.out.println("asked about " + host + " " + session.getPeerHost());
                    return answer;
                });
                try {
                    System.out.println(server + " " + answer + " " + text(connection.getInputStream()));
                } catch (IOException e) {
                    failed(server + " " + answer, e);
                }
            }
        }
        System.out.println(asked);
    }

    static class Remembers implements X509TrustManager {
        final boolean rejects;

        Remembers(boolean rejects) {
            this.rejects = rejects;
        }

        @Override
        public void checkClientTrusted(X509Certificate[] chain, String type) {}

        @Override
        public void checkServerTrusted(X509Certificate[] chain, String type) throws CertificateException {
            System.out.println(chain.length + " " + chain[0].getSubjectX500Principal() + " "
                + (type.equals("UNKNOWN") || type.startsWith("ECDHE")));
            if (rejects) throw new CertificateException("not this one");
        }

        @Override
        public X509Certificate[] getAcceptedIssuers() {
            return new X509Certificate[0];
        }
    }

    static void contexts() throws Exception {
        for (boolean rejects : new boolean[] {false, true}) {
            SSLContext context = SSLContext.getInstance("TLS");
            try {
                context.getSocketFactory();
            } catch (IllegalStateException e) {
                failed("not ready", e);
            }
            context.init(null, new TrustManager[] {new Remembers(rejects)}, null);
            for (String server : new String[] {"untrusted", "other"}) {
                HttpsURLConnection connection = (HttpsURLConnection) url(server, "/hello").openConnection();
                connection.setSSLSocketFactory(context.getSocketFactory());
                try {
                    System.out.println(server + " " + text(connection.getInputStream()));
                } catch (IOException e) {
                    failed(server, e);
                }
            }
        }
        for (String name : new String[] {"TLSv1.2", "TLSv1.3", "SSL", "Default", "TLSv9"}) {
            try {
                SSLContext context = SSLContext.getInstance(name);
                if (!name.equals("Default")) context.init(null, null, null);
                System.out.println(context.getProtocol() + " "
                    + String.join(",", context.getDefaultSSLParameters().getProtocols()));
            } catch (Exception e) {
                failed(name, e);
            }
        }
    }

    static void sockets() throws Exception {
        SSLSocketFactory factory = (SSLSocketFactory) SSLSocketFactory.getDefault();
        try (SSLSocket socket = (SSLSocket) factory.createSocket("localhost", PORTS.get("trusted"))) {
            socket.setEnabledProtocols(new String[] {"TLSv1.2"});
            socket.setEnabledCipherSuites(new String[] {"TLS_ECDHE_RSA_WITH_AES_128_GCM_SHA256"});
            SSLParameters parameters = socket.getSSLParameters();
            System.out.println(parameters.getEndpointIdentificationAlgorithm());
            parameters.setEndpointIdentificationAlgorithm("HTTPS");
            socket.setSSLParameters(parameters);
            System.out.println(socket.getSession().getCipherSuite() + " " + socket.getSession().getProtocol());
            socket.getOutputStream().write("GET /hello HTTP/1.0\r\n\r\n".getBytes());
            String answer = text(socket.getInputStream());
            System.out.println(answer.substring(answer.indexOf("\r\n\r\n") + 4) + " " + socket.isClosed());
        }
        // Without a request to check it, the name does not matter.
        try (Socket plain = new Socket("localhost", PORTS.get("other"));
            SSLSocket socket = (SSLSocket) factory.createSocket(plain, "localhost", PORTS.get("other"), true)) {
            socket.startHandshake();
            System.out.println(socket.isConnected() + " " + socket.getSession().getPeerPrincipal());
            socket.close();
            System.out.println(plain.isClosed() + " " + socket.isClosed());
            try {
                socket.getInputStream();
            } catch (IOException e) {
                failed("closed", e);
            }
        }
        // Closing it ends a read on another thread. On the JVM that read
        // throws or finds the end, whichever comes first.
        SSLSocket blocked = (SSLSocket) factory.createSocket("localhost", PORTS.get("trusted"));
        blocked.startHandshake();
        Thread reader = new Thread(() -> {
            try {
                int read = blocked.getInputStream().read();
                System.out.println(read < 0 ? "the read ended" : "read " + read);
            } catch (IOException e) {
                System.out.println("the read ended");
            }
        });
        reader.start();
        Thread.sleep(200);
        blocked.close();
        reader.join();
    }

    static void threads() throws Exception {
        List<String> results = Collections.synchronizedList(new ArrayList<>());
        List<Thread> threads = new ArrayList<>();
        for (int i = 0; i < 8; i++) {
            int number = i;
            Thread thread = new Thread(() -> {
                try {
                    for (int j = 0; j < 5; j++) {
                        HttpURLConnection connection = (HttpURLConnection) url("trusted", "/echo").openConnection();
                        connection.setDoOutput(true);
                        byte[] sent = (number + " " + j).repeat(1000).getBytes();
                        connection.getOutputStream().write(sent);
                        ByteArrayOutputStream answer = new ByteArrayOutputStream();
                        connection.getInputStream().transferTo(answer);
                        if (!answer.toString().equals(new String(sent))) results.add("wrong " + number + " " + j);
                    }
                    results.add("done");
                } catch (Exception e) {
                    results.add(e.toString());
                }
            });
            threads.add(thread);
            thread.start();
        }
        for (Thread thread : threads) thread.join();
        System.out.println(results);
    }
}
